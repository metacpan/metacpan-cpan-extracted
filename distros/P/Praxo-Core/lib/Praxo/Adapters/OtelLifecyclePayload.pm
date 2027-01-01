package Praxo::Adapters::OtelLifecyclePayload;

use strict;
use warnings;
use JSON::PP ();

sub _attribute {
    return { key => $_[0], value => { stringValue => "$_[1]" } };
}

sub _stamp { return sprintf('%.0f', $_[0] * 1_000_000_000) }

sub build {
    my ($self, $span, $event) = @_;
    my $start = _stamp($span->{event}{at});
    my $end = _stamp($event->{at});
    my $duration = $event->{at} - $span->{event}{at};
    $duration = 0 if $duration < 0;
    my @attributes = (_attribute('praxo.outcome', $event->{outcome}));
    if ($self->{include_correlation_ids}) {
        for my $pair (
            [run_id => 'praxo.run.id'], [root_run_id => 'praxo.root_run.id'],
            [parent_run_id => 'praxo.parent_run.id'], [session_id => 'praxo.session.id'],
            [action_id => 'praxo.action.id'], [attempt_id => 'praxo.attempt.id'],
        ) {
            my ($key, $label) = @$pair;
            push @attributes, _attribute($label, $event->{$key})
                if defined($event->{$key}) && $event->{$key} ne '';
        }
    }
    my $error = $event->{error};
    if ($error) {
        push @attributes, map { _attribute("praxo.error.$_", $error->{$_}) }
            qw(code category operation);
    }
    my $status = $event->{outcome} eq 'completed' ? 1
        : $event->{outcome} =~ /\A(?:failed|timeout)\z/ ? 2 : 0;
    my $exported = {
        traceId => $span->{traceId}, spanId => $span->{spanId},
        name => $span->{name}, kind => 1,
        startTimeUnixNano => $start, endTimeUnixNano => $end,
        attributes => \@attributes, status => { code => $status },
        flags => hex($span->{flags}),
        links => [ map {
            +{ traceId => $_->{traceId}, spanId => $_->{spanId}, flags => hex($_->{flags}),
                defined($_->{tracestate}) ? (traceState => $_->{tracestate}) : () }
        } @{ $span->{links} } ],
    };
    $exported->{parentSpanId} = $span->{parentSpanId} if $span->{parentSpanId} ne '';
    $exported->{traceState} = $span->{traceState} if defined $span->{traceState};
    my $resource = { attributes => [_attribute('service.name', $self->{service_name})] };
    my @items = ([$self->{endpoint}, { resourceSpans => [{
        resource => $resource, scopeSpans => [{
            scope => { name => 'praxo-core', version => '0.5.0' }, spans => [$exported],
        }],
    }] }]);
    my @metrics;
    my $labels = $error // { code => 'OK', category => 'none',
        operation => $event->{kind} eq 'run' ? 'run.execute'
            : $event->{kind} eq 'modelAttempt' ? 'model.generate' : 'tool.invoke' };
    my $attrs = [map { _attribute($_, $labels->{$_}) } qw(code category operation)];
    my $point = { attributes => $attrs, startTimeUnixNano => $start,
        timeUnixNano => $end, asInt => '1' };
    if ($event->{kind} eq 'run' || $event->{kind} =~ /Attempt\z/) {
        push @metrics, {
            name => $event->{kind} eq 'run' ? 'praxo.execution.runs' : 'praxo.execution.attempts',
            sum => { dataPoints => [$point], aggregationTemporality => 1,
                isMonotonic => JSON::PP::true },
        };
    }
    if ($event->{kind} eq 'run') {
        push @metrics, {
            name => 'praxo.execution.run.duration', unit => 's',
            histogram => { aggregationTemporality => 1, dataPoints => [{
                attributes => $attrs, startTimeUnixNano => $start, timeUnixNano => $end,
                count => '1', sum => $duration, bucketCounts => ['1'], explicitBounds => [],
            }] },
        };
    }
    push @items, [$self->{metrics_endpoint}, { resourceMetrics => [{
        resource => $resource, scopeMetrics => [{
            scope => { name => 'praxo-core', version => '0.5.0' }, metrics => \@metrics,
        }],
    }] }] if @metrics;
    return \@items;
}

1;
