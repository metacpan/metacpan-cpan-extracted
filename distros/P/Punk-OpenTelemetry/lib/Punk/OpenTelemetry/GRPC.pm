package Punk::OpenTelemetry::GRPC;

use 5.010;
use strict;
use warnings;
use Punk::OpenTelemetry ();

our $VERSION = '0.11';

# The protocol half is C (include/otel_grpc.h + xs/grpc.xs). This file is
# documentation.

1;

__END__

=head1 NAME

Punk::OpenTelemetry::GRPC - OTLP over gRPC

=head1 SYNOPSIS

    # an application uses the exporter, with protocol => 'grpc'
    my $exp = Punk::OpenTelemetry::Exporter->new(
        protocol => 'grpc',
        endpoint => 'https://collector:4317',
    );

    # or sets OTEL_EXPORTER_OTLP_PROTOCOL=grpc for Punk::Plugin::OpenTelemetry

=head1 DESCRIPTION

The OTLP/gRPC protocol in pieces: what L<Punk::OpenTelemetry::Exporter>
assembles under C<< protocol => 'grpc' >>, each piece a function of its own
so each can be tested alone.

gRPC is not a framework here and is not a dependency. OTLP/gRPC is a narrow,
fixed use of HTTP/2:

=over 4

=item * C<POST> over HTTP/2 to one fixed path per signal.

=item * C<content-type: application/grpc+proto> and C<te: trailers>.

=item * The body is B<length-prefixed frames>: one byte compressed flag, four
bytes big-endian length, then the same protobuf message the HTTP transport
sends. gRPC changes the framing and the status channel, not the message.

=item * The response is the same framing, and then the part that catches
people out.

=back

=head1 THE STATUS IS IN THE TRAILERS

A gRPC call returns HTTP B<200 even when it fails>. The real outcome is in the
HTTP/2 trailing headers: C<grpc-status> (a number) and C<grpc-message>.

A transport that reads the HTTP status and stops will report every failure as
a success. That is worse than not implementing gRPC at all, because it looks
like it works: telemetry vanishes and every indicator stays green.

For the same reason, a B<missing> C<grpc-status> is not success. It means the
stream ended without the server saying how it went - a transport failure, and
retryable.
L<verdict|/"verdict($have_status, $code, $has_retry_info)">
treats it that way.

=head2 Retryable codes

C<CANCELLED>, C<DEADLINE_EXCEEDED>, C<ABORTED>, C<OUT_OF_RANGE>,
C<UNAVAILABLE> and C<DATA_LOSS>. Everything else is permanent.

C<RESOURCE_EXHAUSTED> is the exception: retryable B<only> when the server sent
C<RetryInfo> in C<grpc-status-details-bin>. Without it the server is refusing
a quota, and retrying a quota refusal on a timer is how a client turns its own
rate limit into an outage.

=head2 Compression

C<gzip> lives in the B<frame flag> and in C<grpc-encoding> - B<not> in HTTP's
C<content-encoding>. Two mechanisms with similar names, and using the HTTP one
produces a request the collector rejects with a confusing message.

=head2 Ports

C<4317> for gRPC, C<4318> for HTTP. Getting this wrong is the single most
common OTLP misconfiguration, which is why
L<default_port|/"default_port($protocol) / headers($compressed)">
states it rather than leaving it to a default somewhere else.

=head1 WHERE THE STATUS IS FOUND

Two places, and both are normal.

=over 4

=item * The B<trailers>, for an ordinary call: C<HEADERS>, then C<DATA>, then
a second C<HEADERS> carrying C<grpc-status>.

=item * The response B<headers>, for a B<Trailers-Only> response. A server
that fails before producing a body sends one C<HEADERS> frame with
C<:status>, the C<grpc-status> and C<END_STREAM>, and no C<DATA> at all -
nghttp2 reports that first frame as C<HCAT_RESPONSE>, so the status lands in
the ordinary header list. A client that looked only at trailers would find no
status on exactly the responses that failed fastest.

=back

L<classify|/"classify($res)">
looks in the trailers first and then the headers, so a trailer wins over a
stale header of the same name. Names are matched without regard to case.
HTTP/2 lowercases them, but an HTTP/1.1 trailer section arrives in the case
the server chose.

=head2 No grpc-status: a proxy answering

A proxy or load balancer in front of the collector answers in plain HTTP,
with no C<grpc-status> at all: a 401 from an auth gateway, a 503 from a
balancer with nothing healthy behind it. Reading each of those as "no status,
retry" would retry the 401 for ever. So a reply with no C<grpc-status> and
an HTTP status other than 200 is mapped the way the gRPC spec says:

    400 INTERNAL            401 UNAUTHENTICATED     403 PERMISSION_DENIED
    404 UNIMPLEMENTED       429, 502, 503, 504 UNAVAILABLE
    anything else UNKNOWN

A C<grpc-status>, when there is one, always takes precedence. HTTP 200 with
no status, and status 0 meaning no response at all, remain "no status":
retryable, never success.

=head1 REQUIREMENTS

L<Fetch> B<0.30 or newer>. Fetch began delivering HTTP/2 trailers in 0.15.
Before that its header callback discarded them, there was no C<grpc-status>
to read, and a client could report nothing but success. 0.30 adds the rest
of what gRPC leans on: C<te: trailers> sent exactly, connection-specific
headers that no longer break an HTTP/2 request, and a stream the server
resets reported as a failed request rather than a short response.

B<HTTP/2 over TLS, which means C<https://> endpoints only.> gRPC is HTTP/2,
Fetch negotiates HTTP/2 only through ALPN in the TLS handshake, and a plain
C<http://> connection speaks HTTP/1.1, which a gRPC server turns away. The
exporter therefore refuses an C<http://> endpoint for C<grpc> when it is
built. Fetch compiles its HTTP/2 and TLS only where C<libnghttp2> and
OpenSSL are present, and without them there is no HTTP/2 for gRPC to use.

Streaming request bodies are deliberately not needed: OTLP uses unary calls,
so one frame goes out and one comes back, which removes the hardest part of a
general gRPC client.

=head1 FUNCTIONS

None are exported.

=head2 path($signal)

The fixed service path. Part of the protocol, not configuration.

=head2 frame($message, $compressed)

The message with its five-byte prefix. The length is B<big-endian>, unlike
every other length in this distribution.

=head2 unframe($buffer)

C<($body, $compressed, $consumed)>, or an empty list when the buffer does not
hold a whole frame yet - which means "not yet" and is not a failure. A length
that would run past the buffer is refused rather than trusted, because it
arrived over a network.

=head2 retryable($code, $has_retry_info)

Whether a gRPC status code may be retried. C<RESOURCE_EXHAUSTED> is the odd
one and needs the second argument: it is retryable only when the server sent
C<RetryInfo> in the details. Without it the server is refusing a quota, and
retrying a quota refusal on a timer is how a client turns its own rate limit
into an outage.

=head2 verdict($have_status, $code, $has_retry_info)

C<0> ok, C<1> retry, C<2> permanent - the same verdicts the HTTP transport
uses, so a caller branches once.

=head2 retry_after($details)

The delay a server named in C<grpc-status-details-bin>, in seconds, or
C<undef>. When the server names one it wins over any computed backoff: it
knows when it will be ready and the client does not.

=head2 default_port($protocol) / headers($compressed)

C<default_port> is C<4317> for C<grpc> and C<4318> for anything else. Stated
here rather than left implicit because pointing a gRPC exporter at the HTTP
port is the most common OTLP misconfiguration there is.

C<headers> is the header list a gRPC request must carry:
C<content-type: application/grpc+proto> and C<te: trailers>, plus
C<grpc-encoding: gzip> when compressed. C<te: trailers> is not optional - it
is how a client tells the server it will read the trailing metadata, and
L</THE STATUS IS IN THE TRAILERS> is where the status lives.

=head2 classify($res)

C<($verdict, $code, $message, $retry_after)> from a L<Fetch::Response>, a
hash with C<status>, C<headers>, and C<trailers> when any were sent. See
L</WHERE THE STATUS IS FOUND> and L</"No grpc-status: a proxy answering">.
For a mapped HTTP status C<$code> is the gRPC code it maps to and
C<$message> names the HTTP status. C<$code> is C<-1> when there was no
status of either kind. The exporter reads its responses through this same
function, so the two cannot disagree.

=head2 send($ua, $endpoint, $signal, $bytes, $timeout)

Frame the payload and POST it to the signal's service path, returning the
agent's future. C<$endpoint> is a scheme, host and port with B<no path>,
since the path belongs to the protocol.

This is the bare form, with no compression, no metadata, no deadline and no
check of the endpoint. The exporter under C<< protocol => 'grpc' >> adds all
of those and is what an application should use.

=head1 SEE ALSO

L<Punk::OpenTelemetry::Exporter>, which exports over gRPC through these
functions and over HTTP without them, and L<Punk::OpenTelemetry::Config> for
the C<OTEL_EXPORTER_OTLP_PROTOCOL> setting that picks between the two.

=head1 AUTHOR

LNATION <email@lnation.org>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION <email@lnation.org>.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
