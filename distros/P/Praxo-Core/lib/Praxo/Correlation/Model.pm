package Praxo::Correlation::Model;

use strict;
use warnings;
use Encode ();
use Praxo::Errors ();
use Praxo::Json ();

use constant SPEC_VERSION => '0.5.0';
use constant INVALID_CODE => 'AGENT_CORRELATION_INVALID';
use constant CONFLICT_CODE => 'AGENT_CORRELATION_CONFLICT';
use constant PROPAGATION_KIND => 'praxo/correlation';
use constant PROPAGATION_VERSION => '0.5.0';
use constant MCP_META_KEY => 'praxo.correlation/0.5.0';

my @REF_TYPES = qw(scope correlation session process checkpoint run event namespace
    registryAgent principal instance policyEvaluation policyDecision approval grant
    humanDecision effect receipt operation twin assertion snapshot sandbox external);

my %CAUSAL_EDGES = (
    'triggered-by' => [qw(event operation process)],
    'retry-of' => [qw(run operation)],
    'resume-of' => [qw(run checkpoint)],
    'compensates' => [qw(effect operation)],
    'authorized-by' => [qw(policyDecision)],
    'approved-by' => [qw(approval)],
    'human-decided-by' => [qw(humanDecision)],
    'evaluated-by' => [qw(policyEvaluation)],
    'observes' => [qw(effect receipt assertion)],
    'links-run' => [qw(run)],
);

my @SNAPSHOT_FIELDS = qw(runId rootRunId parentRunId actionId attemptId sessionId
    scopeRef correlationRef sessionRef processRef checkpointRef domainRefs causalLinks);
my @STRING_FIELDS = qw(runId rootRunId parentRunId actionId attemptId sessionId);
my %REF_FIELDS = (
    scopeRef => ['scope'],
    correlationRef => ['correlation'],
    sessionRef => ['session'],
    processRef => ['process'],
    checkpointRef => ['checkpoint'],
);

sub spec_version { return SPEC_VERSION }
sub invalid_code { return INVALID_CODE }
sub conflict_code { return CONFLICT_CODE }
sub propagation_kind { return PROPAGATION_KIND }
sub propagation_version { return PROPAGATION_VERSION }
sub mcp_meta_key { return MCP_META_KEY }
sub ref_types { return @REF_TYPES }
sub causal_edges { return %CAUSAL_EDGES }
sub ref_fields { return %REF_FIELDS }
sub ref_field_types {
    my ($key) = @_;
    return $REF_FIELDS{$key};
}
sub snapshot_fields { return @SNAPSHOT_FIELDS }
sub snapshot_string_fields { return @STRING_FIELDS }
sub max_snapshot_bytes { return 4096 }
sub max_envelope_bytes { return 4096 }
sub max_domain_refs { return 32 }
sub max_causal_links { return 16 }
sub max_worker_domain_refs { return 8 }
sub max_propagation_links { return 8 }
sub max_tracestate_bytes { return 512 }
sub max_tracestate_members { return 32 }
sub own_run_source { return 'praxo-core' }
sub effect_certainties { return qw(not-started proven-no-effect committed unknown) }
sub world_state_kinds { return qw(observed reported derived inferred predicted simulated) }
sub world_basis_statuses { return qw(ready stale unknown conflicted) }
sub real_basis_kinds { return qw(observed reported derived) }

sub invalid {
    my ($detail) = @_;
    Praxo::Errors::praxo_error(INVALID_CODE, $detail // INVALID_CODE);
}

sub conflict {
    my ($detail) = @_;
    Praxo::Errors::praxo_error(CONFLICT_CODE, $detail // CONFLICT_CODE);
}

sub has_control {
    my ($value) = @_;
    return defined($value) && !ref($value) && $value =~ /[\x00-\x1f\x7f]/ ? 1 : 0;
}

sub is_trimmed {
    my ($value) = @_;
    return 0 unless defined($value) && !ref($value);
    return $value =~ /\A\s|\s\z/ ? 0 : 1;
}

sub is_object {
    my ($value) = @_;
    return ref($value) eq 'HASH' ? 1 : 0;
}

sub is_bool {
    my ($value) = @_;
    return defined($value) && Praxo::Json::is_bool($value) ? 1 : 0;
}

sub bool_value {
    my ($value) = @_;
    return $value ? Praxo::Json::true_value() : Praxo::Json::false_value();
}

sub valid_id {
    my ($value) = @_;
    invalid('id must be a non-empty trimmed string')
        unless defined($value) && !ref($value) && $value ne '' && is_trimmed($value);
    invalid('id exceeds length or contains control characters')
        if length($value) > 128 || has_control($value);
    invalid('id format rejected')
        unless $value =~ /\A[A-Za-z0-9._:-]{1,128}\z/;
    return $value;
}

sub valid_session_id {
    my ($value) = @_;
    invalid('sessionId invalid')
        unless defined($value) && !ref($value) && $value ne ''
        && length($value) <= 128 && is_trimmed($value) && !has_control($value);
    return $value;
}

sub validate_ref {
    my ($value, $expected, $untrusted) = @_;
    $untrusted = $untrusted ? 1 : 0;
    invalid('ref must be an object') unless is_object($value);
    my %allowed = map { $_ => 1 } qw(source type id version verified);
    for my $key (keys %$value) {
        invalid('ref contains unknown fields') unless $allowed{$key};
    }
    my $source = $value->{source};
    my $type = $value->{type};
    my $id = $value->{id};
    invalid('ref source invalid')
        unless defined($source) && !ref($source)
        && $source =~ /\A[a-z0-9][a-z0-9._-]{0,63}\z/;
    invalid('ref type not in frozen enum')
        unless defined($type) && !ref($type)
        && (grep { $_ eq $type } @REF_TYPES)
        && $type =~ /\A[a-z][a-zA-Z0-9]{0,63}\z/;
    if (defined $expected) {
        invalid('ref type not allowed for this field or edge')
            unless grep { $_ eq $type } @$expected;
    }
    invalid('ref id invalid')
        unless defined($id) && !ref($id) && $id ne ''
        && length($id) <= 256 && is_trimmed($id) && !has_control($id);
    my %result = (source => $source, type => $type, id => $id);
    if (exists $value->{version}) {
        my $version = $value->{version};
        invalid('ref version invalid')
            unless defined($version) && !ref($version) && $version ne ''
            && length($version) <= 64 && !has_control($version);
        $result{version} = $version;
    }
    my $verified = 0;
    if (exists $value->{verified}) {
        invalid('ref verified must be a boolean') unless is_bool($value->{verified});
        $verified = $value->{verified} ? 1 : 0;
    }
    $verified = 0 if $untrusted;
    $result{verified} = bool_value($verified);
    return \%result;
}

sub project_ref {
    my ($ref) = @_;
    invalid('ref must be an object') unless is_object($ref);
    my %result = (source => $ref->{source}, type => $ref->{type}, id => $ref->{id});
    $result{version} = $ref->{version} if exists $ref->{version};
    return \%result;
}

sub validate_link {
    my ($value, $untrusted) = @_;
    $untrusted = $untrusted ? 1 : 0;
    invalid('causal link must have exactly type and target')
        unless is_object($value) && keys(%$value) == 2
        && exists($value->{type}) && exists($value->{target});
    my $type = $value->{type};
    invalid('causal edge type not in frozen enum')
        unless defined($type) && !ref($type) && exists($CAUSAL_EDGES{$type});
    my $target = validate_ref($value->{target}, $CAUSAL_EDGES{$type}, $untrusted);
    return { type => $type, target => $target };
}

sub ref_key {
    my ($ref) = @_;
    return [$ref->{source}, $ref->{type}, $ref->{id}, $ref->{version}];
}

sub key_string {
    my ($key) = @_;
    return Praxo::Json::stringify($key);
}

sub link_key {
    my ($link) = @_;
    return [$link->{type}, ref_key($link->{target})];
}

sub validate_snapshot {
    my ($value, $untrusted) = @_;
    $untrusted = $untrusted ? 1 : 0;
    invalid('snapshot must be an object') unless is_object($value);
    my %fields = map { $_ => 1 } @SNAPSHOT_FIELDS;
    for my $key (keys %$value) {
        invalid('snapshot contains unknown fields') unless $fields{$key};
    }
    my %result;
    for my $key (@STRING_FIELDS) {
        next unless exists $value->{$key};
        my $item = $value->{$key};
        $result{$key} = $key eq 'sessionId'
            ? valid_session_id($item)
            : valid_id($item);
    }
    invalid('run cannot be its own parent')
        if exists($result{runId}) && exists($result{parentRunId})
        && $result{runId} eq $result{parentRunId};
    for my $key (keys %REF_FIELDS) {
        next unless exists $value->{$key};
        my $item = $value->{$key};
        invalid("$key must be omitted when absent, not null") unless defined $item;
        $result{$key} = validate_ref($item, $REF_FIELDS{$key}, $untrusted);
    }
    if (exists $value->{domainRefs}) {
        my $raw = $value->{domainRefs};
        invalid('domainRefs exceeds limit')
            unless ref($raw) eq 'ARRAY' && @$raw <= max_domain_refs();
        my (%seen, @merged);
        for my $item (@$raw) {
            my $ref = validate_ref($item, undef, $untrusted);
            my $key = key_string(ref_key($ref));
            next if $seen{$key}++;
            push @merged, $ref;
        }
        $result{domainRefs} = \@merged if @merged;
    }
    if (exists $value->{causalLinks}) {
        my $raw = $value->{causalLinks};
        invalid('causalLinks exceeds limit')
            unless ref($raw) eq 'ARRAY' && @$raw <= max_causal_links();
        my (%seen, @merged);
        for my $item (@$raw) {
            my $link = validate_link($item, $untrusted);
            my $key = key_string(link_key($link));
            next if $seen{$key}++;
            push @merged, $link;
        }
        $result{causalLinks} = \@merged if @merged;
    }
    invalid('snapshot exceeds byte budget') if byte_len(\%result) > max_snapshot_bytes();
    return deep_copy(\%result);
}

sub deep_copy {
    my ($value) = @_;
    if (ref($value) eq 'HASH') {
        return { map { $_ => deep_copy($value->{$_}) } keys %$value };
    }
    if (ref($value) eq 'ARRAY') {
        return [ map { deep_copy($_) } @$value ];
    }
    return $value;
}

sub canonical_json {
    my ($value) = @_;
    return Praxo::Json::stringify($value);
}

sub wire_bytes {
    my ($text) = @_;
    return '' unless defined $text;
    return Encode::is_utf8($text) ? Encode::encode('UTF-8', $text) : $text;
}

sub byte_len {
    my ($value) = @_;
    if (defined($value) && !ref($value)) {
        return length(wire_bytes($value));
    }
    return length(wire_bytes(canonical_json($value)));
}

1;
