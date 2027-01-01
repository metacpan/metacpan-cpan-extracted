package Praxo::Correlation::Propagation;

use strict;
use warnings;
use Encode ();
use Praxo::Correlation::Model ();
use Praxo::Json ();

my @ENVELOPE_KEYS = qw(kind version runId rootRunId sessionId correlationRef
    sessionRef processRef checkpointRef domainRefs causalLinks);

sub _zero_hex {
    my ($value) = @_;
    return $value =~ /\A0+\z/ ? 1 : 0;
}

sub validate_traceparent {
    my ($value) = @_;
    Praxo::Correlation::Model::invalid(
        'traceparent must be a string of at most 55 characters')
        unless defined($value) && !ref($value) && length($value) <= 55;
    Praxo::Correlation::Model::invalid(
        'traceparent must be strict lowercase version 00')
        unless $value =~ /\A00-([0-9a-f]{32})-([0-9a-f]{16})-([0-9a-f]{2})\z/;
    my ($trace_id, $span_id, $flags) = ($1, $2, $3);
    Praxo::Correlation::Model::invalid('traceparent trace-id must not be all zero')
        if _zero_hex($trace_id);
    Praxo::Correlation::Model::invalid('traceparent parent-id must not be all zero')
        if _zero_hex($span_id);
    my $sampled = (hex($flags) & 1) ? 1 : 0;
    return {
        version => '00',
        traceId => $trace_id,
        spanId => $span_id,
        flags => $flags,
        sampled => Praxo::Correlation::Model::bool_value($sampled),
    };
}

sub format_traceparent {
    my ($trace_id, $span_id, $flags) = @_;
    $flags = '01' unless defined $flags;
    Praxo::Correlation::Model::invalid(
        'trace-id must be 32 lowercase hex characters')
        unless defined($trace_id) && !ref($trace_id)
        && $trace_id =~ /\A[0-9a-f]{32}\z/ && !_zero_hex($trace_id);
    Praxo::Correlation::Model::invalid(
        'span-id must be 16 lowercase hex characters')
        unless defined($span_id) && !ref($span_id)
        && $span_id =~ /\A[0-9a-f]{16}\z/ && !_zero_hex($span_id);
    Praxo::Correlation::Model::invalid(
        'trace flags must be 2 lowercase hex characters')
        unless defined($flags) && !ref($flags) && $flags =~ /\A[0-9a-f]{2}\z/;
    my $value = "00-$trace_id-$span_id-$flags";
    validate_traceparent($value);
    return $value;
}

sub validate_tracestate {
    my ($value) = @_;
    return [] unless defined $value;
    Praxo::Correlation::Model::invalid('tracestate must be a string')
        if ref($value);
    Praxo::Correlation::Model::invalid('tracestate contains control characters')
        if Praxo::Correlation::Model::has_control($value);
    Praxo::Correlation::Model::invalid('tracestate exceeds byte limit')
        if Praxo::Correlation::Model::byte_len($value)
        > Praxo::Correlation::Model::max_tracestate_bytes();
    Praxo::Correlation::Model::invalid('tracestate must not be empty when present')
        if $value =~ /\A\s*\z/;
    my @members = split /,/, $value, -1;
    Praxo::Correlation::Model::invalid('tracestate exceeds member limit')
        if @members > Praxo::Correlation::Model::max_tracestate_members();
    my (%seen, @parsed);
    for my $member (@members) {
        my $text = $member;
        $text =~ s/\A\s+//;
        $text =~ s/\s+\z//;
        Praxo::Correlation::Model::invalid("tracestate member missing '='")
            unless index($text, '=') >= 0;
        my ($key, $val) = split /=/, $text, 2;
        Praxo::Correlation::Model::invalid('tracestate key invalid')
            unless defined($key) && !ref($key)
            && $key =~ /\A(?:[a-z][a-z0-9_*\/:-]{0,255}|[a-z0-9][a-z0-9_-]*\@[a-z][a-z0-9_*-]{0,255})\z/;
        Praxo::Correlation::Model::invalid('duplicate tracestate key')
            if $seen{$key}++;
        Praxo::Correlation::Model::invalid('tracestate value invalid')
            unless defined($val) && $val ne ''
            && $val =~ /\A[\x20-\x2b\x2d-\x3c\x3e-\x7e]+\z/
            && $val !~ /\A /
            && $val !~ / \z/;
        push @parsed, { key => $key, value => $val };
    }
    return \@parsed;
}

sub _format_state {
    my ($members) = @_;
    return join(',', map { "$_->{key}=$_->{value}" } @$members);
}

sub encode_observation {
    my ($options) = @_;
    Praxo::Correlation::Model::invalid('options must be an object')
        unless Praxo::Correlation::Model::is_object($options);
    my $trace_id = $options->{trace_id};
    my $span_id = $options->{span_id};
    my $flags = $options->{flags};
    $flags = '01' unless defined $flags;
    my $tracestate = $options->{tracestate};
    my $traceparent = $options->{traceparent};
    if (defined $traceparent) {
        my $parsed = validate_traceparent($traceparent);
        Praxo::Correlation::Model::invalid(
            'provide traceparent or trace_id/span_id, not both')
            if defined($trace_id) || defined($span_id);
        ($trace_id, $span_id, $flags) =
            ($parsed->{traceId}, $parsed->{spanId}, $parsed->{flags});
    }
    my $formatted = format_traceparent($trace_id, $span_id, $flags);
    my %headers = (traceparent => $formatted);
    if (defined $tracestate) {
        my $parsed_state = validate_tracestate($tracestate);
        $headers{tracestate} = _format_state($parsed_state) if @$parsed_state;
    }
    return \%headers;
}

sub decode_observation {
    my ($headers) = @_;
    Praxo::Correlation::Model::invalid('headers must be an object')
        unless Praxo::Correlation::Model::is_object($headers);
    my %lowered;
    for my $key (keys %$headers) {
        my $value = $headers->{$key};
        Praxo::Correlation::Model::invalid(
            'header names and values must be strings')
            unless !ref($key) && defined($value) && !ref($value);
        Praxo::Correlation::Model::invalid(
            'header value contains control characters')
            if Praxo::Correlation::Model::has_control($value);
        $lowered{lc $key} = $value;
    }
    Praxo::Correlation::Model::invalid('traceparent header is required')
        unless exists $lowered{traceparent};
    my $parsed = validate_traceparent($lowered{traceparent});
    my $tracestate;
    if (exists $lowered{tracestate}) {
        my $parsed_state = validate_tracestate($lowered{tracestate});
        $tracestate = @$parsed_state ? _format_state($parsed_state) : undef;
    }
    return {
        traceId => $parsed->{traceId},
        spanId => $parsed->{spanId},
        flags => $parsed->{flags},
        sampled => $parsed->{sampled},
        tracestate => $tracestate,
    };
}

sub encode_envelope {
    my ($snapshot) = @_;
    my $validated = Praxo::Correlation::Model::validate_snapshot($snapshot);
    Praxo::Correlation::Model::invalid(
        'propagated snapshot requires runId and rootRunId')
        unless exists $validated->{runId} && exists $validated->{rootRunId};
    my %envelope = (
        kind => Praxo::Correlation::Model::propagation_kind(),
        version => Praxo::Correlation::Model::propagation_version(),
        runId => $validated->{runId},
        rootRunId => $validated->{rootRunId},
    );
    $envelope{sessionId} = $validated->{sessionId}
        if exists $validated->{sessionId};
    for my $key (qw(correlationRef sessionRef processRef checkpointRef)) {
        $envelope{$key} = Praxo::Correlation::Model::project_ref($validated->{$key})
            if exists $validated->{$key};
    }
    if (exists $validated->{domainRefs}) {
        my $refs = $validated->{domainRefs};
        Praxo::Correlation::Model::invalid('domainRefs exceeds propagation limit')
            if @$refs > Praxo::Correlation::Model::max_worker_domain_refs();
        $envelope{domainRefs} = [
            map { Praxo::Correlation::Model::project_ref($_) } @$refs
        ];
    }
    if (exists $validated->{causalLinks}) {
        my $links = $validated->{causalLinks};
        Praxo::Correlation::Model::invalid('causalLinks exceeds propagation limit')
            if @$links > Praxo::Correlation::Model::max_propagation_links();
        $envelope{causalLinks} = [
            map {
                {
                    type => $_->{type},
                    target => Praxo::Correlation::Model::project_ref($_->{target}),
                }
            } @$links
        ];
    }
    Praxo::Correlation::Model::invalid('envelope exceeds byte budget')
        if Praxo::Correlation::Model::byte_len(\%envelope)
        > Praxo::Correlation::Model::max_envelope_bytes();
    return \%envelope;
}

sub decode_envelope {
    my ($value) = @_;
    Praxo::Correlation::Model::invalid('envelope must be an object')
        unless Praxo::Correlation::Model::is_object($value);
    my %allowed = map { $_ => 1 } @ENVELOPE_KEYS;
    for my $key (keys %$value) {
        Praxo::Correlation::Model::invalid('envelope contains unknown fields')
            unless $allowed{$key};
    }
    Praxo::Correlation::Model::invalid('envelope kind or version mismatch')
        unless defined($value->{kind}) && !ref($value->{kind})
        && $value->{kind} eq Praxo::Correlation::Model::propagation_kind()
        && defined($value->{version}) && !ref($value->{version})
        && $value->{version} eq Praxo::Correlation::Model::propagation_version();
    Praxo::Correlation::Model::invalid('envelope exceeds byte budget')
        if Praxo::Correlation::Model::byte_len($value)
        > Praxo::Correlation::Model::max_envelope_bytes();
    my %snapshot;
    for my $key (qw(runId rootRunId sessionId correlationRef sessionRef
            processRef checkpointRef)) {
        $snapshot{$key} = $value->{$key} if exists $value->{$key};
    }
    Praxo::Correlation::Model::invalid('envelope requires runId and rootRunId')
        unless exists($snapshot{runId}) && exists($snapshot{rootRunId});
    my @limits = (
        [domainRefs => Praxo::Correlation::Model::max_worker_domain_refs()],
        [causalLinks => Praxo::Correlation::Model::max_propagation_links()],
    );
    for my $pair (@limits) {
        my ($key, $limit) = @$pair;
        next unless exists $value->{$key};
        my $raw = $value->{$key};
        Praxo::Correlation::Model::invalid(
            "envelope $key exceeds propagation limit")
            unless ref($raw) eq 'ARRAY' && @$raw <= $limit;
        $snapshot{$key} = $raw;
    }
    my $validated = Praxo::Correlation::Model::validate_snapshot(\%snapshot, 1);
    my $false = Praxo::Correlation::Model::bool_value(0);
    for my $key (qw(correlationRef sessionRef processRef checkpointRef)) {
        $validated->{$key}{verified} = $false if exists $validated->{$key};
    }
    for my $ref (@{ $validated->{domainRefs} // [] }) {
        $ref->{verified} = $false;
    }
    for my $link (@{ $validated->{causalLinks} // [] }) {
        $link->{target}{verified} = $false;
    }
    return $validated;
}

sub encode_worker {
    my ($snapshot) = @_;
    my $envelope = encode_envelope($snapshot);
    my $encoded = Praxo::Correlation::Model::canonical_json($envelope);
    Praxo::Correlation::Model::invalid('worker envelope exceeds byte budget')
        if Praxo::Correlation::Model::byte_len($encoded)
        > Praxo::Correlation::Model::max_envelope_bytes();
    return $encoded;
}

sub decode_worker {
    my ($payload) = @_;
    Praxo::Correlation::Model::invalid('worker payload must be a JSON string')
        unless defined($payload) && !ref($payload);
    Praxo::Correlation::Model::invalid('worker envelope exceeds byte budget')
        if Praxo::Correlation::Model::byte_len($payload)
        > Praxo::Correlation::Model::max_envelope_bytes();
    my $bytes = Encode::is_utf8($payload)
        ? Encode::encode('UTF-8', $payload) : $payload;
    my $data = eval { Praxo::Json::parse($bytes) };
    my $error = $@;
    Praxo::Correlation::Model::invalid('worker payload is not valid JSON')
        if $error;
    return decode_envelope($data);
}

sub encode_mcp_meta {
    my ($snapshot) = @_;
    return {
        Praxo::Correlation::Model::mcp_meta_key() => encode_envelope($snapshot),
    };
}

sub decode_mcp_meta {
    my ($meta) = @_;
    Praxo::Correlation::Model::invalid('MCP _meta must be an object')
        unless Praxo::Correlation::Model::is_object($meta);
    my $key = Praxo::Correlation::Model::mcp_meta_key();
    Praxo::Correlation::Model::invalid('MCP _meta missing correlation entry')
        unless exists $meta->{$key};
    return decode_envelope($meta->{$key});
}

sub _project_untrusted {
    my ($ref) = @_;
    my $projected = Praxo::Correlation::Model::project_ref($ref);
    $projected->{verified} = Praxo::Correlation::Model::bool_value(0);
    return $projected;
}

sub adopt_context {
    my ($incoming, $local_run_id, $session_id, $host_scope_ref) = @_;
    my $validated = Praxo::Correlation::Model::validate_snapshot($incoming, 1);
    Praxo::Correlation::Model::invalid('propagated context has no runId')
        unless exists $validated->{runId};
    my $run_id = Praxo::Correlation::Model::valid_id($local_run_id);
    Praxo::Correlation::Model::invalid(
        'adopted runId must differ from propagated runId')
        if $run_id eq $validated->{runId};
    my %result = (runId => $run_id, rootRunId => $run_id);
    if (defined $session_id) {
        $result{sessionId} = $session_id;
    } elsif (exists $validated->{sessionId}) {
        $result{sessionId} = $validated->{sessionId};
    }
    for my $key (qw(correlationRef sessionRef processRef checkpointRef)) {
        $result{$key} = _project_untrusted($validated->{$key})
            if exists $validated->{$key};
    }
    if (defined $host_scope_ref) {
        $result{scopeRef} = Praxo::Correlation::Model::validate_ref(
            $host_scope_ref, ['scope'], 0);
    }
    if (exists $validated->{domainRefs}) {
        my $refs = $validated->{domainRefs};
        my @take = @$refs > Praxo::Correlation::Model::max_worker_domain_refs()
            ? @{$refs}[0 .. Praxo::Correlation::Model::max_worker_domain_refs() - 1]
            : @$refs;
        $result{domainRefs} = [ map { _project_untrusted($_) } @take ];
    }
    my @links = map {
        {
            type => $_->{type},
            target => _project_untrusted($_->{target}),
        }
    } @{ $validated->{causalLinks} // [] };
    my $new_link = {
        type => 'links-run',
        target => {
            source => Praxo::Correlation::Model::own_run_source(),
            type => 'run',
            id => $validated->{runId},
            verified => Praxo::Correlation::Model::bool_value(0),
        },
    };
    my $new_key = Praxo::Correlation::Model::key_string(
        Praxo::Correlation::Model::link_key($new_link));
    my $duplicate = 0;
    for my $link (@links) {
        if (Praxo::Correlation::Model::key_string(
                Praxo::Correlation::Model::link_key($link)) eq $new_key) {
            $duplicate = 1;
            last;
        }
    }
    push @links, $new_link unless $duplicate;
    if (@links) {
        Praxo::Correlation::Model::invalid('adopted causalLinks exceed snapshot limit')
            if @links > Praxo::Correlation::Model::max_causal_links();
        $result{causalLinks} = \@links;
    }
    return Praxo::Correlation::Model::validate_snapshot(\%result);
}

sub adopt_worker_context {
    my ($payload, $local_run_id, $session_id, $host_scope_ref) = @_;
    return adopt_context(
        decode_worker($payload), $local_run_id, $session_id, $host_scope_ref);
}

sub adopt_mcp_context {
    my ($meta, $local_run_id, $session_id, $host_scope_ref) = @_;
    return adopt_context(
        decode_mcp_meta($meta), $local_run_id, $session_id, $host_scope_ref);
}

1;
