package Praxo::Adapters::Otel;

use strict;
use warnings;
use HTTP::Tiny ();
use Time::HiRes ();
use Praxo::Errors qw(praxo_error);
use Praxo::Json ();

my $MAX_BODY = 512;

sub new {
    my ($class, %args) = @_;
    if (($args{lifecycle_mode} // '') eq 'lifecycle-v1') {
        require Praxo::Adapters::OtelLifecycle;
        return Praxo::Adapters::OtelLifecycle->new(%args);
    }
    return bless {
        endpoint => $args{endpoint} // '',
        service_name => $args{service_name} // 'praxo-core',
        allowed_data_keys => $args{allowed_data_keys} // [],
        transport => $args{transport},
        include_correlation_ids => $args{include_correlation_ids} ? 1 : 0,
        clock => $args{clock},
        timeout => $args{timeout} // 10,
    }, $class;
}

sub emit {
    my ($self, $event) = @_;
    praxo_error('OTEL_URL', 'otel: endpoint is required')
        if $self->{endpoint} eq '';
    my $nanos = $self->{clock}
        ? $self->{clock}->()
        : int(Time::HiRes::gettimeofday() * 1_000_000_000);
    my $body = Praxo::Json::stringify($self->_payload($event, $nanos));
    my $headers = { 'content-type' => 'application/json' };
    my $response = $self->{transport}
        ? $self->{transport}->($self->{endpoint}, $body, $headers)
        : $self->_post($body, $headers);
    my $status = $response->{status} // 0;
    return if $status >= 200 && $status < 300;
    my $text = $response->{body} // '';
    $text = substr($text, 0, $MAX_BODY) if length($text) > $MAX_BODY;
    praxo_error('OTEL_HTTP', "otel: HTTP $status: $text");
}

sub _payload {
    my ($self, $event, $nanos) = @_;
    my $stamp = "$nanos";
    my $data = ref($event->{data}) eq 'HASH' ? $event->{data} : {};
    my $key = join('|',
        $event->{sessionId} // '',
        $event->{runId} // '',
        $event->{type} // '',
        $stamp,
        Praxo::Json::stringify($data),
    );
    my $trace_id = _stable_id("trace-a:$key") . _stable_id("trace-b:$key")
        . _stable_id("trace-c:$key") . _stable_id("trace-d:$key");
    my $span_id = _stable_id("span-a:$key") . _stable_id("span-b:$key");
    my @attributes = (
        _attribute('praxo.event.type', $event->{type} // ''),
    );
    if ($self->{include_correlation_ids}) {
        push @attributes, _attribute('praxo.session.id', $event->{sessionId})
            if ($event->{sessionId} // '') ne '';
        push @attributes, _attribute('praxo.run.id', $event->{runId})
            if ($event->{runId} // '') ne '';
    }
    push @attributes, _attribute('praxo.event.at', $stamp);
    for my $name (@{ $self->{allowed_data_keys} }) {
        next unless exists $data->{$name};
        push @attributes,
            _attribute("praxo.event.data.$name", _text($data->{$name}));
    }
    my $service = $self->{service_name} eq ''
        ? 'praxo-core'
        : $self->{service_name};
    return {
        resourceSpans => [
            {
                resource => {
                    attributes => [
                        _attribute('service.name', $service),
                    ],
                },
                scopeSpans => [
                    {
                        scope => { name => 'praxo-core' },
                        spans => [
                            {
                                traceId => $trace_id,
                                spanId => $span_id,
                                name => 'praxo.' . ($event->{type} // ''),
                                kind => 1,
                                startTimeUnixNano => $stamp,
                                endTimeUnixNano => $stamp,
                                attributes => \@attributes,
                            },
                        ],
                    },
                ],
            },
        ],
    };
}

sub _attribute {
    my ($key, $value) = @_;
    return {
        key => $key,
        value => { stringValue => defined $value ? "$value" : '' },
    };
}

sub _text {
    my ($value) = @_;
    return $value if defined $value && !ref $value;
    return Praxo::Json::stringify($value);
}

sub _stable_id {
    my ($text) = @_;
    my $hash = 0x811c9dc5;
    for my $byte (unpack 'C*', $text) {
        $hash ^= $byte;
        $hash = ($hash * 0x01000193) & 0xFFFFFFFF;
    }
    return sprintf('%08x', $hash);
}

sub _post {
    my ($self, $body, $headers) = @_;
    my $http = HTTP::Tiny->new(
        timeout => $self->{timeout},
        max_redirect => 0,
        max_size => 64 * 1024,
    );
    my $response = $http->post(
        $self->{endpoint},
        { headers => $headers, content => $body },
    );
    return {
        status => $response->{status} // 0,
        body => $response->{content} // '',
    };
}

package Praxo::Adapters::OtelMetrics;

sub new {
    my ($class, %args) = @_;
    return bless {
        endpoint => $args{endpoint} // 'http://127.0.0.1:4318/v1/metrics',
        service_name => $args{service_name} // 'praxo-core',
        transport => $args{transport},
        clock => $args{clock},
        timeout => $args{timeout} // 10,
    }, $class;
}

sub record_failure {
    my ($self, $labels) = @_;
    my $bounded = $self->_validate_labels($labels);
    my $nanos = $self->{clock}
        ? $self->{clock}->()
        : int(Time::HiRes::gettimeofday() * 1_000_000_000);
    my $stamp = "$nanos";
    my $attributes = [
        _attribute('code', $bounded->{code}),
        _attribute('category', $bounded->{category}),
        _attribute('operation', $bounded->{operation}),
    ];
    my $point = {
        attributes => $attributes,
        startTimeUnixNano => $stamp,
        timeUnixNano => $stamp,
        asInt => '1',
    };
    my $metric = {
        name => 'praxo.execution.failures',
        description => 'Execution failures with bounded classification labels',
        unit => '{failure}',
        sum => {
            dataPoints => [$point],
            aggregationTemporality => 2,
            isMonotonic => \1,
        },
    };
    my $service = $self->{service_name} eq ''
        ? 'praxo-core'
        : $self->{service_name};
    my $payload = {
        resourceMetrics => [
            {
                resource => {
                    attributes => [_attribute('service.name', $service)],
                },
                scopeMetrics => [
                    {
                        scope => { name => 'praxo-core' },
                        metrics => [$metric],
                    },
                ],
            },
        ],
    };
    my $body = Praxo::Json::stringify($payload);
    my $headers = { 'content-type' => 'application/json' };
    my $response = $self->{transport}
        ? $self->{transport}->($self->{endpoint}, $body, $headers)
        : $self->_post($body, $headers);
    my $status = $response->{status} // 0;
    return if $status >= 200 && $status < 300;
    my $text = $response->{body} // '';
    $text = substr($text, 0, $MAX_BODY) if length($text) > $MAX_BODY;
    Praxo::Errors::praxo_error('OTEL_HTTP', "otel: HTTP $status: $text");
}

sub _validate_labels {
    my ($self, $labels) = @_;
    Praxo::Errors::praxo_error(
        'AGENT_INVALID_OPTIONS', 'execution: metric labels must be a hash')
        unless ref($labels) eq 'HASH';
    my @allowed = qw(code category operation);
    for my $key (keys %$labels) {
        unless ($key eq 'code' || $key eq 'category' || $key eq 'operation') {
            Praxo::Errors::praxo_error(
                'AGENT_INVALID_OPTIONS',
                "execution: unbounded metric label: $key");
        }
    }
    my %bounded;
    for my $field (@allowed) {
        my $value = $labels->{$field};
        unless (defined($value) && !ref($value) && "$value" ne '') {
            Praxo::Errors::praxo_error(
                'AGENT_INVALID_OPTIONS',
                "execution: missing metric label: $field");
        }
        $bounded{$field} = "$value";
    }
    return \%bounded;
}

sub _attribute {
    my ($key, $value) = @_;
    return {
        key => $key,
        value => { stringValue => defined $value ? "$value" : '' },
    };
}

sub _post {
    my ($self, $body, $headers) = @_;
    my $http = HTTP::Tiny->new(
        timeout => $self->{timeout},
        max_redirect => 0,
        max_size => 64 * 1024,
    );
    my $response = $http->post(
        $self->{endpoint},
        { headers => $headers, content => $body },
    );
    return {
        status => $response->{status} // 0,
        body => $response->{content} // '',
    };
}

1;
