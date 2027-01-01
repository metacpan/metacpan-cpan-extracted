package Praxo::ExecutionCorrelation;

use strict;
use warnings;
use Praxo::Errors ();
use Praxo::Correlation::Model ();
use Praxo::Correlation::Transitions ();
use Praxo::Correlation::Propagation ();
use Praxo::Correlation::Mapping ();

our $current;

sub current {
    return $current;
}

sub _run_scope {
    my ($run_id, $session_id, $code) = @_;
    my $parent = $current;
    my $root_run_id = $run_id;
    my $parent_run_id = '';
    if (defined $parent) {
        $parent_run_id = $parent->{run_id} // '';
        $root_run_id = (defined($parent->{root_run_id}) && $parent->{root_run_id} ne '')
            ? $parent->{root_run_id}
            : $parent->{run_id};
    }
    my $correlation = {
        run_id => $run_id,
        root_run_id => $root_run_id,
        parent_run_id => $parent_run_id,
        session_id => $session_id // '',
    };
    return _with_value($correlation, $code);
}

sub _with_value {
    my ($correlation, $code) = @_;
    local $current = $correlation;
    return $code->();
}

sub spec_version { return Praxo::Correlation::Model::spec_version() }
sub invalid_code { return Praxo::Correlation::Model::invalid_code() }
sub conflict_code { return Praxo::Correlation::Model::conflict_code() }
sub propagation_kind { return Praxo::Correlation::Model::propagation_kind() }
sub propagation_version { return Praxo::Correlation::Model::propagation_version() }
sub mcp_meta_key { return Praxo::Correlation::Model::mcp_meta_key() }
sub ref_types { return Praxo::Correlation::Model::ref_types() }
sub causal_edges { return Praxo::Correlation::Model::causal_edges() }
sub product_types { return Praxo::Correlation::Mapping::product_types() }
sub canonical_json { return Praxo::Correlation::Model::canonical_json($_[0]) }

sub error_code {
    my ($error) = @_;
    return '' unless defined $error;
    return Praxo::Errors::error_code($error) if ref($error);
    return $error;
}

sub validate_id { return Praxo::Correlation::Model::valid_id($_[0]) }

sub validate_ref {
    my ($ref, $expected, $untrusted) = @_;
    if (defined($expected) && !ref($expected)) {
        my $flag = $expected;
        my $looks_bool = Praxo::Correlation::Model::is_bool($flag)
            || (defined($flag) && !ref($flag) && ($flag eq '0' || $flag eq '1'));
        if ($looks_bool && !defined($untrusted)) {
            $untrusted = $flag;
            $expected = undef;
        }
    }
    return Praxo::Correlation::Model::validate_ref(
        $ref, $expected, $untrusted ? 1 : 0);
}

sub project_ref { return Praxo::Correlation::Model::project_ref($_[0]) }
sub validate_link {
    my ($link, $untrusted) = @_;
    return Praxo::Correlation::Model::validate_link($link, $untrusted ? 1 : 0);
}
sub validate_snapshot {
    my ($snapshot, $untrusted) = @_;
    return Praxo::Correlation::Model::validate_snapshot(
        $snapshot, $untrusted ? 1 : 0);
}
sub validate_snapshot_untrusted {
    return Praxo::Correlation::Model::validate_snapshot($_[0], 1);
}
sub validate_traceparent {
    return Praxo::Correlation::Propagation::validate_traceparent($_[0]);
}
sub format_traceparent {
    my ($trace_id, $span_id, $flags) = @_;
    return Praxo::Correlation::Propagation::format_traceparent(
        $trace_id, $span_id, defined($flags) ? $flags : '01');
}
sub validate_tracestate {
    return Praxo::Correlation::Propagation::validate_tracestate($_[0]);
}

sub encode_observation {
    my ($first, $span_id, $flags, $tracestate, $traceparent) = @_;
    my $options;
    if (Praxo::Correlation::Model::is_object($first)) {
        $options = $first;
    } else {
        $options = {
            trace_id => $first,
            span_id => $span_id,
        };
        $options->{flags} = $flags if defined $flags;
        $options->{tracestate} = $tracestate if defined $tracestate;
        $options->{traceparent} = $traceparent if defined $traceparent;
    }
    return Praxo::Correlation::Propagation::encode_observation($options);
}

sub decode_observation {
    return Praxo::Correlation::Propagation::decode_observation($_[0]);
}
sub encode_envelope {
    return Praxo::Correlation::Propagation::encode_envelope($_[0]);
}
sub decode_envelope {
    return Praxo::Correlation::Propagation::decode_envelope($_[0]);
}
sub encode_worker {
    return Praxo::Correlation::Propagation::encode_worker($_[0]);
}
sub decode_worker {
    return Praxo::Correlation::Propagation::decode_worker($_[0]);
}
sub encode_mcp_meta {
    return Praxo::Correlation::Propagation::encode_mcp_meta($_[0]);
}
sub decode_mcp_meta {
    return Praxo::Correlation::Propagation::decode_mcp_meta($_[0]);
}

sub adopt_context {
    my ($incoming, $local_run_id, $session_id, $host_scope_ref) = @_;
    return Praxo::Correlation::Propagation::adopt_context(
        $incoming, $local_run_id, $session_id, $host_scope_ref);
}
sub adopt_worker_context {
    my ($payload, $local_run_id, $session_id, $host_scope_ref) = @_;
    return Praxo::Correlation::Propagation::adopt_worker_context(
        $payload, $local_run_id, $session_id, $host_scope_ref);
}
sub adopt_mcp_context {
    my ($meta, $local_run_id, $session_id, $host_scope_ref) = @_;
    return Praxo::Correlation::Propagation::adopt_mcp_context(
        $meta, $local_run_id, $session_id, $host_scope_ref);
}

sub start_run {
    my ($parent, $run_id, $session_id, $host) = @_;
    if (defined($session_id) && ref($session_id) eq 'HASH' && !defined($host)
        && (exists($session_id->{session_id}) || exists($session_id->{host}))) {
        my $options = $session_id;
        $session_id = $options->{session_id};
        $host = $options->{host};
    }
    return Praxo::Correlation::Transitions::start_run(
        $parent, $run_id, $session_id, $host);
}
sub start_action {
    return Praxo::Correlation::Transitions::start_action($_[0], $_[1]);
}
sub start_attempt {
    return Praxo::Correlation::Transitions::start_attempt($_[0], $_[1]);
}
sub authorize_retry {
    return Praxo::Correlation::Transitions::authorize_retry($_[0]);
}
sub resume_run {
    my ($previous, $new_run_id, $checkpoint_ref, $relation, $host_scope_ref) = @_;
    return Praxo::Correlation::Transitions::resume_run(
        $previous, $new_run_id, $checkpoint_ref, $relation, $host_scope_ref);
}
sub add_causal_link {
    my ($snapshot, $link, $untrusted) = @_;
    return Praxo::Correlation::Transitions::add_causal_link(
        $snapshot, $link, $untrusted ? 1 : 0);
}
sub add_domain_ref {
    my ($snapshot, $ref, $untrusted) = @_;
    return Praxo::Correlation::Transitions::add_domain_ref(
        $snapshot, $ref, $untrusted ? 1 : 0);
}
sub resolve_context {
    my ($explicit, $ambient, $untrusted_explicit) = @_;
    return Praxo::Correlation::Transitions::resolve_context(
        $explicit, $ambient, $untrusted_explicit ? 1 : 0);
}
sub project {
    my ($snapshot, $include_scope_ref, $include_domain_refs) = @_;
    if (defined($include_scope_ref)
        && ref($include_scope_ref) eq 'HASH') {
        my $options = $include_scope_ref;
        $include_scope_ref = $options->{include_scope_ref};
        $include_domain_refs = $options->{include_domain_refs};
    }
    return Praxo::Correlation::Transitions::project(
        $snapshot, $include_scope_ref ? 1 : 0, $include_domain_refs ? 1 : 0);
}

sub map_ref {
    my ($product, $kind, $record, $trusted) = @_;
    return Praxo::Correlation::Mapping::map_ref(
        $product, $kind, $record, $trusted ? 1 : 0);
}
sub map_nomivela_evidence {
    return Praxo::Correlation::Mapping::map_nomivela_evidence($_[0]);
}
sub map_eidovela_context {
    return Praxo::Correlation::Mapping::map_eidovela_context($_[0], $_[1]);
}
sub map_symbivela_record {
    return Praxo::Correlation::Mapping::map_symbivela_record($_[0]);
}
sub map_rheovela_record {
    return Praxo::Correlation::Mapping::map_rheovela_record($_[0]);
}
sub map_aegivela_record {
    return Praxo::Correlation::Mapping::map_aegivela_record($_[0]);
}
sub map_harmovela_envelope {
    return Praxo::Correlation::Mapping::map_harmovela_envelope($_[0]);
}
sub map_ontovela_assertion {
    return Praxo::Correlation::Mapping::map_ontovela_assertion($_[0]);
}
sub map_ontovela_effect {
    return Praxo::Correlation::Mapping::map_ontovela_effect($_[0]);
}
sub map_kelivela_record {
    return Praxo::Correlation::Mapping::map_kelivela_record($_[0]);
}

1;
