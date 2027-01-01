package Praxo::Adapters::OtelLifecycle;

use strict;
use warnings;
use HTTP::Tiny ();
use Praxo::Json ();
use Praxo::Lifecycle ();
use Praxo::ExecutionCorrelation ();
use Praxo::Adapters::OtelLifecyclePayload ();

our $remote;
my %names = (
    run => 'agent.run', policy => 'policy.evaluate',
    modelAction => 'model.generate', modelAttempt => 'model.attempt',
    toolAction => 'tool.invoke', toolAttempt => 'tool.attempt',
);

sub new {
    my ($class, %args) = @_;
    my $capacity = $args{queue_capacity} // 256;
    my $active_capacity = $args{active_capacity} // 1024;
    die "otel: invalid queue capacity\n"
        unless $capacity =~ /\A[1-9][0-9]*\z/ && $capacity <= 65536;
    die "otel: invalid active capacity\n"
        unless $active_capacity =~ /\A[1-9][0-9]*\z/ && $active_capacity <= 65536;
    return bless {
        endpoint => $args{endpoint} // 'http://127.0.0.1:4318/v1/traces',
        metrics_endpoint => $args{metrics_endpoint} // 'http://127.0.0.1:4318/v1/metrics',
        service_name => substr($args{service_name} // 'praxo-core', 0, 128),
        transport => $args{transport}, timeout => $args{timeout} // 10,
        include_correlation_ids => $args{include_correlation_ids} ? 1 : 0,
        queue_capacity => $capacity, active_capacity => $active_capacity,
        queue => [], active => {}, order => [], dropped => 0, export_failures => 0,
    }, $class;
}

sub with_remote_parent {
    my ($self, $headers, $links, $code) = @_;
    my $parent = defined($headers)
        ? Praxo::ExecutionCorrelation::decode_observation($headers) : undef;
    $links //= [];
    die "otel: invalid propagation links\n"
        unless ref($links) eq 'ARRAY' && @$links <= 16;
    my @parsed = map { Praxo::ExecutionCorrelation::decode_observation($_) } @$links;
    local $remote = { parent => $parent, links => \@parsed };
    return $code->();
}

sub inject {
    my ($self) = @_;
    my $context = Praxo::Lifecycle::current();
    return {} unless $context;
    my $run_id = $context->{identity}{run_id};
    for my $key (reverse @{ $self->{order} }) {
        my $span = $self->{active}{$key};
        next unless $span && $span->{event}{run_id} eq $run_id;
        return Praxo::ExecutionCorrelation::encode_observation({
            trace_id => $span->{traceId}, span_id => $span->{spanId},
            flags => $span->{flags}, tracestate => $span->{traceState},
        });
    }
    return {};
}

sub _key {
    my ($event) = @_;
    return join('|', map { $event->{$_} // '' }
        qw(run_id kind action_id attempt_id));
}

sub _hex {
    my $id = Praxo::Lifecycle::new_id();
    $id =~ s/-//g;
    return $id;
}

sub observe_lifecycle {
    my ($self, $event) = @_;
    return unless $names{$event->{kind} // ''};
    my $key = _key($event);
    if ($event->{phase} eq 'start') {
        if (keys(%{ $self->{active} }) >= $self->{active_capacity}) {
            $self->{dropped}++;
            return;
        }
        my $parent;
        for my $candidate (reverse @{ $self->{order} }) {
            my $span = $self->{active}{$candidate};
            next unless $span;
            my $previous = $span->{event};
            if ($event->{kind} eq 'run') {
                next unless $previous->{run_id} eq ($event->{parent_run_id} // '');
            } else {
                next unless $previous->{run_id} eq $event->{run_id};
                next unless $previous->{kind} eq 'run'
                    || (($previous->{action_id} // '') eq ($event->{action_id} // '')
                        && $previous->{kind} =~ /Action\z/);
            }
            $parent = $span;
            last;
        }
        my $incoming = !$parent && $event->{kind} eq 'run' && $remote
            ? $remote->{parent} : undef;
        my $span = {
            event => { %$event }, name => $names{$event->{kind}},
            traceId => $parent ? $parent->{traceId} : $incoming ? $incoming->{traceId} : _hex(),
            spanId => substr(_hex(), 0, 16),
            parentSpanId => $parent ? $parent->{spanId} : $incoming ? $incoming->{spanId} : '',
            flags => $parent ? $parent->{flags} : $incoming ? $incoming->{flags} : '01',
            traceState => $parent ? $parent->{traceState} : $incoming ? $incoming->{tracestate} : undef,
            links => $event->{kind} eq 'run' && $remote ? $remote->{links} : [],
        };
        $self->{active}{$key} = $span;
        push @{ $self->{order} }, $key;
        return;
    }
    return unless $event->{phase} eq 'end';
    my $span = delete $self->{active}{$key};
    return unless $span;
    @{ $self->{order} } = grep { $_ ne $key } @{ $self->{order} };
    my $payloads = Praxo::Adapters::OtelLifecyclePayload::build($self, $span, $event);
    for my $item (@$payloads) {
        if (@{ $self->{queue} } >= $self->{queue_capacity}) {
            $self->{dropped}++;
        } else { push @{ $self->{queue} }, $item }
    }
}

sub flush {
    my ($self, $limit) = @_;
    $limit //= $self->{queue_capacity};
    die "otel: invalid flush limit\n"
        unless $limit =~ /\A[0-9]+\z/ && $limit <= 65536;
    return 0 if $self->{flushing};
    local $self->{flushing} = 1;
    my $sent = 0;
    for (1 .. $limit) {
        my $item = shift @{ $self->{queue} };
        last unless $item;
        my ($url, $payload) = @$item;
        my $ok = eval {
            my $body = Praxo::Json::stringify($payload);
            my $headers = { 'content-type' => 'application/json' };
            my $response = $self->{transport}
                ? $self->{transport}->($url, $body, $headers)
                : HTTP::Tiny->new(timeout => $self->{timeout}, max_redirect => 0,
                    max_size => 65536)->post($url, { headers => $headers, content => $body });
            my $status = $response->{status} // 0;
            die "otel: export failed\n" unless $status >= 200 && $status < 300;
            1;
        };
        if ($ok) { $sent++ } else { $self->{export_failures}++ }
    }
    return $sent;
}

sub stats {
    my ($self) = @_;
    return {
        queued => scalar @{ $self->{queue} }, active => scalar keys %{ $self->{active} },
        dropped => $self->{dropped}, export_failures => $self->{export_failures},
    };
}

1;
