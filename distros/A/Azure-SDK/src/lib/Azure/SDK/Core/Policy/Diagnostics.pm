use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Core::Policy;

class Azure::SDK::Core::Policy::Diagnostics :isa(Azure::SDK::Core::Policy) {
    use Time::HiRes ();

    field $enabled     :param :reader = 1;
    field $logger      :param :reader = undef;
    field $id_generator :param = undef;

    ADJUST {
        $id_generator //= \&_default_request_id;
    }

    method send ($context, $request, $next) {
        my $request_id = $context->request_id
            // $request->header('x-ms-client-request-id')
            // $id_generator->();

        $context->set_request_id($request_id);
        $request->set_header('x-ms-client-request-id', $request_id);

        $self->_log("request $request_id @{[ $request->method ]} @{[ _redact_url($request->url) ]}")
            if $enabled;

        my $response = $next->($context, $request);

        $self->_log("response $request_id status @{[ $response->status ]}")
            if $enabled;

        return $response;
    }

    method _log ($line) {
        return unless defined $logger;
        $logger->($line);
        return;
    }

    sub _redact_url ($url) {
        $url =~ s/\?.*\z/?[redacted]/s;
        return $url;
    }

    # NOTE (SAST: cryptographically weak PRNG): this UUID-shaped value is a
    # correlation id (x-ms-client-request-id) only, never a token, key, nonce, or
    # anti-CSRF value, so non-cryptographic rand is intentional. Do not copy this
    # generator into a security-sensitive context. If a CSPRNG dependency ever
    # arrives for an unrelated need, swap it in via the id_generator parameter.
    sub _default_request_id () {
        my @hex = map { sprintf '%04x', int rand 0x10000 } 1 .. 8;
        return sprintf '%s%s-%s-4%s-%x%s-%s%s%s',
            $hex[0], $hex[1], $hex[2],
            substr($hex[3], 1),
            8 + int(rand 4), substr($hex[4], 1),
            $hex[5], $hex[6], $hex[7];
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Core::Policy::Diagnostics - request id and log correlation policy

=head1 DESCRIPTION

C<Azure::SDK::Core::Policy::Diagnostics> ensures every request carries a client
request id. It reuses an id already present on the context or the
C<x-ms-client-request-id> header, otherwise it generates one. The id is written
back to both the context and the request header so later policies, the
transport, and the service share the same correlation id.

When a logger is supplied, the policy emits a redaction-safe one-line summary on
the way out and back. Only the method, URL, status, and request id are logged;
no headers or bodies are written, so secrets are never emitted.

This is a per-call policy: it should run once, before the retry boundary.

=head1 CONSTRUCTOR

=head2 new

Named parameters:

=over 4

=item C<enabled>

Optional flag controlling whether log lines are emitted. Defaults to true.

=item C<logger>

Optional coderef invoked with a single log line. Defaults to C<undef> (no
logging).

=item C<id_generator>

Optional coderef returning a new request id. Defaults to an internal UUID v4
generator built on Perl's non-cryptographic C<rand>. This is intentional: the
request id is a correlation identifier only, never a token, key, nonce, or
anti-CSRF value, so predictability has no security impact. Supply a coderef
here if a deployment ever needs a CSPRNG-backed id for another reason.

=back

=head1 METHODS

=head2 send

Assigns the request id, optionally logs, and delegates to C<$next>.

=head1 SEE ALSO

L<Azure::SDK::Core::Policy>, L<Azure::SDK::Core::Context>

=cut
