use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK::Core::Error {
    use Carp qw(croak);
    use Scalar::Util qw(blessed);

    field $message        :param :reader = undef;
    field $status         :param :reader = undef;
    field $code           :param :reader = undef;
    field $body           :param :reader = undef;
    field $max_body_bytes :param         = 16 * 1024;

    ADJUST {
        croak 'Azure::SDK::Core::Error requires a message'
            unless defined $message && length $message;

        # CWE-770 defense-in-depth: cap the stored server body so a hostile or
        # runaway error response cannot balloon memory or log volume. The raw
        # bytes up to the cap are preserved (see log_safe for a log-safe view).
        if (defined $body && $max_body_bytes > 0 && length $body > $max_body_bytes) {
            $body = substr($body, 0, $max_body_bytes) . '...[truncated]';
        }
    }

    method throw () {
        die $self;
    }

    method to_string () {
        # to_string is documented as single-line, so the (untrusted) message and
        # code are sanitized to neutralize embedded CR/LF and control characters.
        my $detail = _sanitize_for_log($message);
        $detail .= " (status $status)"                     if defined $status;
        $detail .= ' [' . _sanitize_for_log($code) . ']'   if defined $code;
        return $detail;
    }

    method as_hashref () {
        return {
            message => $message,
            status  => $status,
            code    => $code,
            body    => $body,
        };
    }

    method log_safe () {
        return {
            message => _sanitize_for_log($message),
            status  => $status,
            code    => _sanitize_for_log($code),
            body    => _sanitize_for_log($body),
        };
    }

    # Collapse runs of control characters (including CR/LF and tab) to a single
    # space so untrusted server-supplied text cannot forge or split log lines
    # (CWE-117) when a caller logs the error.
    sub _sanitize_for_log ($value) {
        return undef unless defined $value;
        $value =~ s/[\x00-\x1f\x7f]+/ /g;
        return $value;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Core::Error - normalized error object for the Perl Azure SDK core

=head1 SYNOPSIS

  Azure::SDK::Core::Error->new(
      message => 'The specified container does not exist.',
      status  => 404,
      code    => 'ContainerNotFound',
      body    => $raw_body,
  )->throw;

=head1 DESCRIPTION

C<Azure::SDK::Core::Error> is the uniform error type for the SDK core. It
preserves the HTTP status, the service error code, a human-readable message,
and the raw response body so callers and diagnostics get a consistent shape
regardless of which client raised the error.

Errors are thrown as exception objects (via C<die>), so callers can use
C<try>/C<catch> and inspect the fields directly.

=head2 Untrusted fields and logging

C<message>, C<code>, and C<body> are copied verbatim from the (untrusted) server
response and may contain CR/LF or other control characters. Logging them raw can
forge or split log lines (CWE-117) or echo sensitive content (CWE-532/CWE-209).
Do not log C<as_hashref> or the raw accessors directly. Use L</log_safe> (or
L</to_string>, which is already sanitized) when writing an error to a log; the
raw fields remain available via the accessors for programmatic use and
debugging.

As a defense-in-depth bound, the stored C<body> is truncated to C<max_body_bytes>
(16 KiB by default) at construction, with a C<...[truncated]> marker appended, so
a hostile or runaway error response cannot balloon memory or log volume.

=head1 CONSTRUCTOR

=head2 new

Named parameters:

=over 4

=item C<message>

Required. A human-readable error message.

=item C<status>

Optional HTTP status code.

=item C<code>

Optional service-specific error code.

=item C<body>

Optional raw response body. Stored verbatim up to C<max_body_bytes>; longer
bodies are truncated with a C<...[truncated]> marker.

=item C<max_body_bytes>

Optional cap on the number of stored body bytes. Defaults to 16 KiB. A value of
C<0> (or negative) disables truncation.

=back

=head1 METHODS

=head2 message

Returns the error message.

=head2 status

Returns the HTTP status code, or C<undef>.

=head2 code

Returns the service error code, or C<undef>.

=head2 body

Returns the raw response body (truncated to C<max_body_bytes>), or C<undef>. This
is untrusted server data; see L</log_safe> before logging it.

=head2 throw

Throws the error object via C<die>.

=head2 to_string

Returns a single-line string combining the message, status, and code. The
message and code are sanitized (control characters collapsed to spaces) so the
result is safe to log as a single line.

=head2 as_hashref

Returns a hashref of the error fields with the raw, unsanitized C<message>,
C<code>, and C<body>. Intended for programmatic inspection, B<not> for logging;
use L</log_safe> to obtain a log-safe view.

=head2 log_safe

Returns a hashref with the same shape as L</as_hashref>, but with C<message>,
C<code>, and C<body> sanitized (runs of control characters, including CR/LF,
collapsed to a single space) so an untrusted server response cannot forge or
split log lines (CWE-117/CWE-532). C<status> is numeric and passed through
unchanged.

=head1 SEE ALSO

L<Azure::SDK::Core::Response>

=cut
