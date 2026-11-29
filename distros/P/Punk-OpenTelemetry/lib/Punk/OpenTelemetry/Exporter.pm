package Punk::OpenTelemetry::Exporter;

use 5.010;
use strict;
use warnings;
use Punk::OpenTelemetry ();
use Punk::OpenTelemetry::Encode ();
use Fetch ();          # the default user agent, constructed from C by name

our $VERSION = '0.11';

# All of it is C (include/otel_export.h + xs/exporter.xs). The `use` lines
# above are load-bearing: the XS reaches Fetch and the encoders BY NAME.

1;

__END__


=head1 NAME

Punk::OpenTelemetry::Exporter - OTLP over HTTP and gRPC

=head1 SYNOPSIS

    my $exp = Punk::OpenTelemetry::Exporter->new(
        endpoint => 'http://localhost:4318',
        protocol => 'http/protobuf',
        headers  => { 'x-api-key' => $key },
    );

    my $bytes = $exp->encode(traces => $payload);

    # OTLP/gRPC: the same messages over HTTP/2, which means over TLS
    my $grpc = Punk::OpenTelemetry::Exporter->new(
        endpoint    => 'https://collector:4317',
        protocol    => 'grpc',
        compression => 'gzip',
    );

=head1 DESCRIPTION

The OTLP transport, over HTTP (C<http/protobuf>, C<http/json>) and over gRPC
(C<grpc>): endpoint resolution, what a response means, the partial-success
readers, C<Retry-After> and C<RetryInfo>, and the backoff policy. Both
protocols send the same protobuf message. gRPC changes how it is framed and
where the outcome comes back, and nothing else. See L</gRPC>.

The object is a blessed hash and stays one, with the keys C<new> has always
set. C<< $e->{protocol} >> and C<< $e->{stats}{dropped}++ >> are part of the
interface, not an implementation detail that happened to be visible.

=head2 Endpoints

    endpoint  => 'http://collector:4318'         # /v1/traces is APPENDED
    endpoints => { traces => 'https://x/ingest' } # used EXACTLY as given

That asymmetry is in the spec and surprises everybody once. A per-signal
endpoint keeps whatever path it has, because collectors are routinely deployed
behind a path prefix and appending to it would break every one of them.

Over B<gRPC> there is no such asymmetry. Every endpoint, general or
per-signal, is C<https://host:port>, and each gets its service path
appended, because that path belongs to the protocol and not to the
configuration:

    /opentelemetry.proto.collector.trace.v1.TraceService/Export
    /opentelemetry.proto.collector.metrics.v1.MetricsService/Export
    /opentelemetry.proto.collector.logs.v1.LogsService/Export

=head2 What a response means

=over 4

=item * B<2xx> is success - unless the body carries a C<partial_success>
naming rejected spans, which is B<not> a failure and B<not> retryable, but has
to be counted. Data silently disappearing while every dashboard stays green is
the worst failure mode this component has.

=item * B<429, 502, 503, 504> are retryable, honouring C<Retry-After>.

=item * Everything else is permanent. Drop it, count it, and do not spend the
next hour asking a collector that has already said no.

=item * B<No response at all> is a transport failure and is retried. The
request failed, through a connection error, a timeout, or an HTTP/2 stream
the server reset, or the agent reported status 0. Either way the collector
never refused anything.

=back

That is OTLP/HTTP. Over gRPC the HTTP status is 200 whatever happened, and
the outcome is read from the trailers. See L</gRPC>.

=head2 gRPC

    protocol => 'grpc', endpoint => 'https://collector:4317'

OTLP/gRPC is a narrow, fixed use of HTTP/2 and sits directly on L<Fetch>.
L<Punk::OpenTelemetry::GRPC> describes the protocol pieces.

=over 4

=item * B<https:// only.> gRPC is HTTP/2, which L<Fetch> negotiates only in
the TLS handshake, so a plain C<http://> connection speaks HTTP/1.1 and a
gRPC server turns it away. C<new> therefore B<croaks>, with the reason, for
an C<http://> endpoint or per-signal endpoint and for one carrying a path,
rather than letting every export fail at the collector. A collector that
listens in plain text is reached with C<http/protobuf> on port 4318.

=item * B<The request> is the encoded message inside a five-byte gRPC
frame, POSTed with C<content-type: application/grpc+proto>, C<te: trailers>
and a C<grpc-timeout> derived from C<timeout>. The configured C<headers>
travel as gRPC metadata with lowercased names. Any that would contradict
what the protocol writes itself (C<content-type>, C<te>, C<grpc-encoding>,
C<grpc-timeout>, C<content-encoding>) are left out.

=item * B<Compression.> C<< compression => 'gzip' >> sets the B<frame flag>
and sends C<grpc-encoding: gzip>. HTTP's C<Content-Encoding> is never used,
since a collector rejects it.

=item * B<The outcome is in the trailers.> A gRPC call answers HTTP 200
whether it worked or not. The result is C<grpc-status>, read from the
trailers, or from the headers for a Trailers-Only reply, and mapped onto
the four verdicts above so a caller branches once:

    0 OK                               ok, or partial (below)
    CANCELLED, DEADLINE_EXCEEDED,
    ABORTED, OUT_OF_RANGE,
    UNAVAILABLE, DATA_LOSS             retry
    RESOURCE_EXHAUSTED                 retry with RetryInfo, else permanent
    anything else                      permanent
    no grpc-status at all              retry, never success

A delay the server names in C<RetryInfo> (C<grpc-status-details-bin>) takes
precedence over the computed backoff. A partial success arrives inside the
response frame and is counted exactly as it is over HTTP.

=item * B<A proxy in front of the collector> answers in HTTP with no
C<grpc-status>. The gRPC spec's mapping then applies: 401 UNAUTHENTICATED
and 403 PERMISSION_DENIED are permanent, while 429, 502, 503 and 504 are
UNAVAILABLE and retried with C<Retry-After> honoured. An auth gateway's 401
is thus not retried for ever.

=back

B<4317> is the gRPC port and B<4318> the OTLP/HTTP port. Pointing one
protocol at the other's port is the OTLP mistake made most often, and the
boot line (L<Punk::OpenTelemetry::Config/diagnostic>) warns about it.

=head2 Backoff

Exponential from one second to a thirty second ceiling, with B<full jitter>.
The jitter is not decoration: a fleet of workers that all failed at the same
moment and all back off by the same amount retries in a thundering herd, which
is how a collector that was briefly slow stays down.
L<backoff|/"backoff($attempt, $retry_after)"> is pure,
so the policy is tested directly rather than inferred from timings.

=head1 METHODS

=head2 new(%opt)

C<endpoint>, C<endpoints>, C<protocol> (C<http/protobuf>, C<http/json> or
C<grpc>), C<headers>, C<timeout> (default 10), C<compression> (C<none> or
C<gzip>), C<max_retries> (default 5), C<ua>. An unknown protocol croaks here
and not at the first export. So does a C<grpc> endpoint of any shape but
C<https://host:port> (see L</gRPC>). Without a C<ua> one is built with
C<< Fetch->new >> at the configured timeout.

=head2 encode($signal, $payload)

The payload as bytes for the configured protocol.

=head2 backoff($attempt, $retry_after)

The delay before attempt C<$attempt>. A C<Retry-After> from the server wins
outright.

=head2 stats

A copy of the counters: what was exported, rejected, dropped, retried, and how
many attempts failed. A telemetry layer that cannot report its own losses is
asking to be trusted for no reason.

=head1 SEE ALSO

L<Punk::OpenTelemetry::GRPC>, the framing and status rules behind
C<< protocol => 'grpc' >>, and
L<Punk::OpenTelemetry::Encode>, which renders what this sends.
L<Punk::Plugin::OpenTelemetry> is what drives it, and
L<Punk::OpenTelemetry::Config> documents the C<OTEL_EXPORTER_OTLP_*>
variables that configure it.

=head1 AUTHOR

LNATION <email@lnation.org>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION <email@lnation.org>.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
