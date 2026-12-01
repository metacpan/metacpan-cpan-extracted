use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Core::Transport;
use Azure::SDK::Core::Error;
use Azure::SDK::Core::Response;

class Azure::SDK::Core::Transport::Default
    :isa(Azure::SDK::Core::Transport) {
    use Carp qw(croak);
    use HTTP::Tiny ();
    use bytes ();

    field $agent              :param :reader = undef;
    field $timeout            :param = 60;
    field $max_response_bytes :param :reader = 64 * 1024 * 1024;

    ADJUST {
        croak 'max_response_bytes must be a non-negative integer'
            unless defined $max_response_bytes && $max_response_bytes =~ /\A\d+\z/;

        $agent //= HTTP::Tiny->new(
            timeout    => $timeout,
            max_size   => $max_response_bytes || undef,
            verify_SSL => 1,
        );

        $agent->max_size($max_response_bytes || undef)
            if $agent->can('max_size');
    }

    method send ($request) {
        my $headers = $request->headers;
        if (exists $headers->{host}) {
            my $wire_host = wire_host($request->url);
            croak 'Host header requires an absolute HTTP(S) request URL'
                unless defined $wire_host;
            croak 'Host header must match the canonical request URL authority'
                unless $headers->{host} eq $wire_host;
            delete $headers->{host};
        }

        my $body = '';
        my $limit_error;
        my $callback_called = 0;
        my $checked_content_length = 0;

        my %options = (
            headers => $headers,
            ( defined $request->body ? ( content => $request->body ) : () ),
        );

        if ($max_response_bytes > 0) {
            $options{data_callback} = sub ($chunk, $partial_response) {
                $callback_called = 1;

                if (!$checked_content_length++) {
                    my $content_length = _content_length($partial_response->{headers});
                    if (defined $content_length && $content_length > $max_response_bytes) {
                        $limit_error = _response_too_large_error(
                            max            => $max_response_bytes,
                            content_length => $content_length,
                            status         => $partial_response->{status},
                        );
                        die $limit_error->to_string . "\n";
                    }
                }

                my $seen = bytes::length($body) + bytes::length($chunk);
                if ($seen > $max_response_bytes) {
                    $limit_error = _response_too_large_error(
                        max    => $max_response_bytes,
                        seen   => $seen,
                        status => $partial_response->{status},
                    );
                    die $limit_error->to_string . "\n";
                }

                $body .= $chunk;
            };
        }

        my $response = eval {
            $agent->request(
                $request->method,
                $request->url,
                \%options,
            );
        };
        my $request_error = $@;

        $limit_error->throw if defined $limit_error;
        die $request_error if $request_error;

        if (_is_backend_max_size_response($response, $max_response_bytes)) {
            _response_too_large_error(max => $max_response_bytes)->throw;
        }

        if ($max_response_bytes > 0 && $response->{status} =~ /^2/) {
            if (!$callback_called) {
                $body = $response->{content} // '';
                my $seen = bytes::length($body);
                _response_too_large_error(
                    max    => $max_response_bytes,
                    seen   => $seen,
                    status => $response->{status},
                )->throw if $seen > $max_response_bytes;
            }
        }
        else {
            $body = $response->{content};
        }

        return Azure::SDK::Core::Response->new(
            status  => $response->{status},
            headers => $response->{headers} // {},
            body    => $body,
        );
    }

    sub _content_length ($headers) {
        return undef unless ref $headers eq 'HASH';
        my $value = $headers->{'content-length'} // $headers->{'Content-Length'};
        $value = $value->[0] if ref $value eq 'ARRAY';
        return undef unless defined $value && $value =~ /\A\s*(\d+)\s*\z/;
        return $1 + 0;
    }

    sub _is_backend_max_size_response ($response, $max) {
        return 0 unless $max > 0 && ref $response eq 'HASH';
        return 0 unless ($response->{status} // 0) == 599;
        return ($response->{content} // '') =~ /\ASize of response body exceeds the maximum allowed of \Q$max\E\s*\z/;
    }

    sub _response_too_large_error (%args) {
        my $max = $args{max};
        my $message;

        if (defined $args{content_length}) {
            $message = "Response Content-Length of $args{content_length} bytes exceeds "
                . "configured max_response_bytes of $max bytes. Increase "
                . "ClientOptions max_response_bytes if this response is expected.";
        }
        elsif (defined $args{seen}) {
            $message = "Response body exceeded configured max_response_bytes of $max bytes "
                . "after receiving $args{seen} bytes. Increase ClientOptions "
                . "max_response_bytes if this response is expected.";
        }
        else {
            $message = "Response body exceeded configured max_response_bytes of $max bytes. "
                . "Increase ClientOptions max_response_bytes if this response is expected.";
        }

        return Azure::SDK::Core::Error->new(
            message => $message,
            status  => $args{status},
            code    => 'ResponseTooLarge',
        );
    }

    # Mirrors HTTP::Tiny's own Host derivation rather than URI->canonical,
    # whose port normalization varies between URI releases (5.40 strips
    # leading zeros, HTTP::Tiny sends the literal port digits).
    sub wire_host ($url) {
        return undef unless defined $url;
        my ($scheme, $authority) = $url =~ m{\A([^:/?#]+)://([^/?#]*)}
            or return undef;
        $scheme = lc $scheme;
        return undef unless $scheme eq 'http' || $scheme eq 'https';

        $authority =~ s/\A[^@]*@//;
        my $port = $authority =~ s/:(\d*)\z// && length $1 ? $1 : undef;
        return undef unless length $authority;

        my $host = lc $authority;
        my $default_port = $scheme eq 'https' ? 443 : 80;
        return defined $port && $port != $default_port ? "$host:$port" : $host;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Core::Transport::Default - default HTTP transport adapter

=head1 SYNOPSIS

  my $transport = Azure::SDK::Core::Transport::Default->new(
      timeout            => 30,
      max_response_bytes => 64 * 1024 * 1024,
  );
  my $response  = $transport->send($request);

=head1 DESCRIPTION

C<Azure::SDK::Core::Transport::Default> implements
L<Azure::SDK::Core::Transport> as the SDK's built-in HTTP transport. It maps an
L<Azure::SDK::Core::Request> onto the underlying HTTP backend request and wraps
the result in an L<Azure::SDK::Core::Response>.

The current backend is C<HTTP::Tiny>. For real Azure endpoints, install
C<IO::Socket::SSL> so HTTPS connections are dependable. The default backend
agent is created with C<verify_SSL =E<gt> 1> so TLS certificates are always
validated, independent of the bundled C<HTTP::Tiny> default.

An explicit C<Host> header must match L</wire_host> for the request URL:
lowercase host, userinfo removed, a port numerically equal to the scheme default
omitted, and any other port preserved verbatim. It remains on the
SDK request for signing, but is omitted from the backend header options because
C<HTTP::Tiny> generates the same wire header itself. A mismatched override throws
before the backend call rather than silently changing the signed authority.

Response bodies are buffered with a configurable byte cap. Successful responses
are accumulated through the backend's C<data_callback> and rejected as soon as
the observed byte count exceeds C<max_response_bytes>. Responses whose
C<Content-Length> header is larger than the cap are rejected before appending the
first body chunk. Non-2xx responses are protected by the backend C<max_size>
path and normalized to the same SDK error shape.

When the cap is exceeded, C<send> throws L<Azure::SDK::Core::Error> with
C<code> set to C<ResponseTooLarge>. The message includes the configured
C<max_response_bytes> value and, when available, the C<Content-Length> or number
of bytes observed before rejection. Increase C<max_response_bytes> only for
workloads that intentionally buffer larger responses; future large-download APIs
should stream instead of raising the core cap.

=head1 CONSTRUCTOR

=head2 new

Named parameters:

=over 4

=item C<agent>

Optional pre-built backend-compatible agent. When omitted, one is created using
C<timeout>.

=item C<timeout>

Optional request timeout in seconds. Defaults to 60.

=item C<max_response_bytes>

Optional maximum response body bytes to buffer. Defaults to 64 MiB. A value of
C<0> disables the cap.

=back

=head1 METHODS

=head2 send

  my $response = $transport->send($request);

Performs the request and returns an L<Azure::SDK::Core::Response>.

=head1 FUNCTIONS

=head2 wire_host

  my $host = Azure::SDK::Core::Transport::Default::wire_host($url);

Returns the C<Host> header value C<HTTP::Tiny> sends for an absolute HTTP(S)
URL, or C<undef> when the URL is not absolute HTTP(S). The value is derived from
the literal URL text, so it does not depend on the installed C<URI> release's
port canonicalization (for example, C<:08443> stays C<:08443>, C<:0443> on
HTTPS is omitted). Signing policies use it so the signed C<Host> always equals
the wire header.

=head1 SEE ALSO

L<Azure::SDK::Core::Transport>

=cut