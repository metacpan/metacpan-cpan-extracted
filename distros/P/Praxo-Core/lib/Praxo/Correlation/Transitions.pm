package Praxo::Correlation::Transitions;

use strict;
use warnings;
use Praxo::Correlation::Model ();

my @HOST_KEYS = qw(scopeRef correlationRef sessionRef processRef);
my @REF_FIELD_KEYS = qw(scopeRef correlationRef sessionRef processRef checkpointRef);
my @STRING_ID_FIELDS = qw(runId rootRunId parentRunId actionId attemptId sessionId);

sub start_run {
    my ($parent, $run_id, $session_id, $host) = @_;
    $run_id = Praxo::Correlation::Model::valid_id($run_id);
    $host = {} unless defined($host) && ref($host) eq 'HASH';
    my %allowed = map { $_ => 1 } @HOST_KEYS;
    for my $key (keys %$host) {
        Praxo::Correlation::Model::invalid('host context contains non-host keys')
            unless $allowed{$key};
    }
    my %host_refs;
    for my $key (keys %$host) {
        $host_refs{$key} = Praxo::Correlation::Model::validate_ref(
            $host->{$key},
            Praxo::Correlation::Model::ref_field_types($key),
            0,
        );
    }
    my %result;
    if (!defined $parent) {
        %result = (runId => $run_id, rootRunId => $run_id);
        $result{sessionId} = $session_id if defined $session_id;
    } else {
        my $p = Praxo::Correlation::Model::validate_snapshot($parent);
        Praxo::Correlation::Model::invalid('parent run has no runId')
            unless defined $p->{runId} && $p->{runId} ne '';
        Praxo::Correlation::Model::invalid('spawn runId must differ from parent runId')
            if $p->{runId} eq $run_id;
        my $root = defined($p->{rootRunId}) && $p->{rootRunId} ne ''
            ? $p->{rootRunId} : $p->{runId};
        %result = (runId => $run_id, rootRunId => $root, parentRunId => $p->{runId});
        for my $key (qw(scopeRef correlationRef processRef sessionRef)) {
            $result{$key} = Praxo::Correlation::Model::deep_copy($p->{$key})
                if exists $p->{$key};
        }
        if (defined $session_id) {
            $result{sessionId} = $session_id;
        } elsif (exists $p->{sessionId}) {
            $result{sessionId} = $p->{sessionId};
        }
    }
    for my $key (keys %host_refs) {
        $result{$key} = $host_refs{$key};
    }
    return Praxo::Correlation::Model::validate_snapshot(\%result);
}

sub start_action {
    my ($snapshot, $action_id) = @_;
    my $result = Praxo::Correlation::Model::validate_snapshot($snapshot);
    $result->{actionId} = Praxo::Correlation::Model::valid_id($action_id);
    delete $result->{attemptId};
    return Praxo::Correlation::Model::validate_snapshot($result);
}

sub start_attempt {
    my ($snapshot, $attempt_id) = @_;
    my $result = Praxo::Correlation::Model::validate_snapshot($snapshot);
    Praxo::Correlation::Model::invalid('attempt requires actionId')
        unless defined $result->{actionId} && $result->{actionId} ne '';
    $attempt_id = Praxo::Correlation::Model::valid_id($attempt_id);
    Praxo::Correlation::Model::invalid('attemptId must be fresh per dispatch')
        if exists($result->{attemptId}) && defined($result->{attemptId})
        && $result->{attemptId} eq $attempt_id;
    $result->{attemptId} = $attempt_id;
    return Praxo::Correlation::Model::validate_snapshot($result);
}

sub authorize_retry {
    my ($input) = @_;
    Praxo::Correlation::Model::invalid('retry input must be an object')
        unless Praxo::Correlation::Model::is_object($input);
    my $certainty = $input->{effectCertainty};
    Praxo::Correlation::Model::invalid('unknown effectCertainty')
        unless defined($certainty) && !ref($certainty)
        && grep { $_ eq $certainty } Praxo::Correlation::Model::effect_certainties();
    for my $key (qw(idempotent hasIdempotencyKey reconciled effectConfirmedAbsent)) {
        if (exists $input->{$key}) {
            Praxo::Correlation::Model::invalid("$key must be boolean")
                unless Praxo::Correlation::Model::is_bool($input->{$key});
        }
    }
    my $idempotent = $input->{idempotent} ? 1 : 0;
    my $has_key = $input->{hasIdempotencyKey} ? 1 : 0;
    my $reconciled = $input->{reconciled} ? 1 : 0;
    my $absent = $input->{effectConfirmedAbsent} ? 1 : 0;
    return {
        allowRetry => Praxo::Correlation::Model::bool_value(0),
        reason => 'committed-effect',
    } if $certainty eq 'committed';
    return {
        allowRetry => Praxo::Correlation::Model::bool_value(1),
        reason => 'no-effect-evidence',
    } if $certainty eq 'not-started' || $certainty eq 'proven-no-effect';
    return {
        allowRetry => Praxo::Correlation::Model::bool_value(1),
        reason => 'reconciled-absent',
    } if $reconciled && $absent;
    return {
        allowRetry => Praxo::Correlation::Model::bool_value(1),
        reason => 'idempotency-key',
    } if $idempotent && $has_key;
    return {
        allowRetry => Praxo::Correlation::Model::bool_value(0),
        reason => 'unknown-effect-no-idempotency',
    };
}

sub resume_run {
    my ($previous, $new_run_id, $checkpoint_ref, $relation, $host_scope_ref) = @_;
    my $p = Praxo::Correlation::Model::validate_snapshot($previous);
    Praxo::Correlation::Model::invalid('previous run has no runId')
        unless defined $p->{runId} && $p->{runId} ne '';
    $new_run_id = Praxo::Correlation::Model::valid_id($new_run_id);
    Praxo::Correlation::Model::invalid('resume must mint a new runId')
        if $new_run_id eq $p->{runId};
    $relation = 'resume-of' unless defined $relation;
    Praxo::Correlation::Model::invalid('resume relation must be resume-of or retry-of')
        unless $relation eq 'resume-of' || $relation eq 'retry-of';
    my $run_target = {
        source => 'praxo-core',
        type => 'run',
        id => $p->{runId},
        verified => Praxo::Correlation::Model::bool_value(1),
    };
    my %result = (
        runId => $new_run_id,
        rootRunId => $new_run_id,
        causalLinks => [{ type => $relation, target => $run_target }],
    );
    if (defined $checkpoint_ref) {
        my $cref = Praxo::Correlation::Model::validate_ref(
            $checkpoint_ref, ['checkpoint'], 0);
        $result{checkpointRef} = $cref;
        push @{ $result{causalLinks} }, { type => $relation, target => $cref };
    }
    for my $key (qw(sessionId correlationRef processRef)) {
        $result{$key} = Praxo::Correlation::Model::deep_copy($p->{$key})
            if exists $p->{$key};
    }
    if (defined $host_scope_ref) {
        $result{scopeRef} = Praxo::Correlation::Model::validate_ref(
            $host_scope_ref, ['scope'], 0);
    }
    return Praxo::Correlation::Model::validate_snapshot(\%result);
}

sub add_causal_link {
    my ($snapshot, $link, $untrusted) = @_;
    my $result = Praxo::Correlation::Model::validate_snapshot($snapshot);
    my $item = Praxo::Correlation::Model::validate_link($link, $untrusted ? 1 : 0);
    my $links = $result->{causalLinks} // [];
    my $key = Praxo::Correlation::Model::key_string(
        Praxo::Correlation::Model::link_key($item));
    for my $existing (@$links) {
        if (Praxo::Correlation::Model::key_string(
                Praxo::Correlation::Model::link_key($existing)) eq $key) {
            return Praxo::Correlation::Model::validate_snapshot($result);
        }
    }
    Praxo::Correlation::Model::invalid('causalLinks limit reached')
        if @$links >= Praxo::Correlation::Model::max_causal_links();
    my @next = (@$links, $item);
    $result->{causalLinks} = \@next;
    return Praxo::Correlation::Model::validate_snapshot($result);
}

sub add_domain_ref {
    my ($snapshot, $ref, $untrusted) = @_;
    my $result = Praxo::Correlation::Model::validate_snapshot($snapshot);
    my $item = Praxo::Correlation::Model::validate_ref($ref, undef, $untrusted ? 1 : 0);
    my $refs = $result->{domainRefs} // [];
    my $key = Praxo::Correlation::Model::key_string(
        Praxo::Correlation::Model::ref_key($item));
    for my $index (0 .. $#$refs) {
        my $existing = $refs->[$index];
        if (Praxo::Correlation::Model::key_string(
                Praxo::Correlation::Model::ref_key($existing)) eq $key) {
            my $verified = ($existing->{verified} && $item->{verified}) ? 1 : 0;
            my %updated = (%$existing, verified =>
                Praxo::Correlation::Model::bool_value($verified));
            $refs->[$index] = \%updated;
            $result->{domainRefs} = $refs;
            return Praxo::Correlation::Model::validate_snapshot($result);
        }
    }
    Praxo::Correlation::Model::invalid('domainRefs limit reached')
        if @$refs >= Praxo::Correlation::Model::max_domain_refs();
    my @next = (@$refs, $item);
    $result->{domainRefs} = \@next;
    return Praxo::Correlation::Model::validate_snapshot($result);
}

sub resolve_context {
    my ($explicit, $ambient, $untrusted_explicit) = @_;
    Praxo::Correlation::Model::invalid('no context provided')
        if !defined($explicit) && !defined($ambient);
    my $a = defined($ambient)
        ? Praxo::Correlation::Model::validate_snapshot($ambient) : undef;
    my $e = defined($explicit)
        ? Praxo::Correlation::Model::validate_snapshot($explicit,
            $untrusted_explicit ? 1 : 0) : undef;
    return Praxo::Correlation::Model::deep_copy($a) if !defined $e;
    return Praxo::Correlation::Model::deep_copy($e) if !defined $a;
    for my $key (qw(runId rootRunId sessionId parentRunId)) {
        if (exists $a->{$key} && exists $e->{$key} && $a->{$key} ne $e->{$key}) {
            Praxo::Correlation::Model::conflict("explicit and ambient disagree on $key");
        }
    }
    for my $key (@REF_FIELD_KEYS) {
        if (exists($a->{$key}) && exists($e->{$key})) {
            my $left = Praxo::Correlation::Model::key_string(
                Praxo::Correlation::Model::ref_key($a->{$key}));
            my $right = Praxo::Correlation::Model::key_string(
                Praxo::Correlation::Model::ref_key($e->{$key}));
            Praxo::Correlation::Model::conflict("explicit and ambient disagree on $key")
                if $left ne $right;
        }
    }
    my $merged = Praxo::Correlation::Model::deep_copy($a);
    for my $key (qw(runId rootRunId sessionId parentRunId)) {
        $merged->{$key} = $e->{$key}
            if !exists($merged->{$key}) && exists($e->{$key});
    }
    for my $key (qw(actionId attemptId)) {
        if (exists $e->{$key}) {
            $merged->{$key} = $e->{$key};
        } elsif (exists $a->{$key}) {
            $merged->{$key} = $a->{$key};
        }
    }
    for my $key (@REF_FIELD_KEYS) {
        if (exists($a->{$key}) && exists($e->{$key})) {
            my $pair = Praxo::Correlation::Model::deep_copy($e->{$key});
            my $verified = ($a->{$key}{verified} && $e->{$key}{verified}) ? 1 : 0;
            $pair->{verified} = Praxo::Correlation::Model::bool_value($verified);
            $merged->{$key} = $pair;
        } elsif (exists $e->{$key}) {
            $merged->{$key} = Praxo::Correlation::Model::deep_copy($e->{$key});
        }
    }
    my (%domain_index, @domain);
    for my $ref (@{ $a->{domainRefs} // [] }) {
        my $key = Praxo::Correlation::Model::key_string(
            Praxo::Correlation::Model::ref_key($ref));
        next if exists $domain_index{$key};
        $domain_index{$key} = scalar @domain;
        push @domain, Praxo::Correlation::Model::deep_copy($ref);
    }
    for my $ref (@{ $e->{domainRefs} // [] }) {
        my $key = Praxo::Correlation::Model::key_string(
            Praxo::Correlation::Model::ref_key($ref));
        if (exists $domain_index{$key}) {
            my $existing = $domain[$domain_index{$key}];
            my $verified = ($existing->{verified} || $ref->{verified}) ? 1 : 0;
            $existing->{verified} = Praxo::Correlation::Model::bool_value($verified);
        } else {
            $domain_index{$key} = scalar @domain;
            push @domain, Praxo::Correlation::Model::deep_copy($ref);
        }
    }
    $merged->{domainRefs} = \@domain if @domain;
    my (%link_index, @links);
    my @all_links = (
        @{ $a->{causalLinks} // [] },
        @{ $e->{causalLinks} // [] },
    );
    for my $link (@all_links) {
        my $key = Praxo::Correlation::Model::key_string(
            Praxo::Correlation::Model::link_key($link));
        if (exists $link_index{$key}) {
            $links[$link_index{$key}] = Praxo::Correlation::Model::deep_copy($link);
        } else {
            $link_index{$key} = scalar @links;
            push @links, Praxo::Correlation::Model::deep_copy($link);
        }
    }
    $merged->{causalLinks} = \@links if @links;
    return Praxo::Correlation::Model::validate_snapshot($merged);
}

sub project {
    my ($snapshot, $include_scope_ref, $include_domain_refs) = @_;
    my $snap = Praxo::Correlation::Model::validate_snapshot($snapshot);
    my %result = (specVersion => Praxo::Correlation::Model::spec_version());
    for my $key (@STRING_ID_FIELDS) {
        $result{$key} = $snap->{$key} if exists $snap->{$key};
    }
    for my $key (qw(correlationRef sessionRef processRef checkpointRef)) {
        $result{$key} = Praxo::Correlation::Model::project_ref($snap->{$key})
            if exists $snap->{$key};
    }
    if ($include_scope_ref && exists $snap->{scopeRef}) {
        $result{scopeRef} = Praxo::Correlation::Model::project_ref($snap->{scopeRef});
    }
    if ($include_domain_refs && exists $snap->{domainRefs}) {
        $result{domainRefs} = [
            map { Praxo::Correlation::Model::project_ref($_) }
            @{ $snap->{domainRefs} }
        ];
    }
    if (exists $snap->{causalLinks}) {
        $result{causalLinks} = [
            map {
                {
                    type => $_->{type},
                    target => Praxo::Correlation::Model::project_ref($_->{target}),
                }
            } @{ $snap->{causalLinks} }
        ];
    }
    return \%result;
}

1;
