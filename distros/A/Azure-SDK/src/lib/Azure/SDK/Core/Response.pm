use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Core::Headers;

class Azure::SDK::Core::Response {
    use Carp qw(croak);
    use JSON::PP ();

    field $status  :param :reader = undef;
    field $headers :param = {};
    field $body    :param :reader = undef;

    ADJUST {
        croak 'Azure::SDK::Core::Response requires a numeric status'
            unless defined $status && $status =~ /\A[0-9]+\z/;
        $status = 0 + $status;
        $headers = Azure::SDK::Core::Headers->new(headers => $headers);
    }

    method headers () {
        return $headers->as_hashref;
    }

    method header ($name) {
        return $headers->get($name);
    }

    method is_success () {
        return $status >= 200 && $status < 300;
    }

    method decoded_json () {
        return undef unless defined $body && length $body;
        return JSON::PP->new->utf8->decode($body);
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Core::Response - HTTP response value object for the Perl Azure SDK core

=head1 SYNOPSIS

  if ($response->is_success) {
      my $data = $response->decoded_json;
  }

=head1 DESCRIPTION

C<Azure::SDK::Core::Response> is a small core C<class> object returned by the
transport and pipeline. It exposes the status code, response headers, and the
raw body, plus a couple of convenience helpers.

Header lookups are case-insensitive.

=head1 CONSTRUCTOR

=head2 new

Named parameters:

=over 4

=item C<status>

Required. The numeric HTTP status code.

=item C<headers>

Optional hashref of response headers. Defaults to an empty hashref.

=item C<body>

Optional raw response body. Defaults to C<undef>.

=back

=head1 METHODS

=head2 header

  my $value = $response->header($name);

Returns the response header value for C<$name>, matched case-insensitively.

=head2 is_success

Returns true when the status code is in the 2xx range.

=head2 decoded_json

Decodes the body as UTF-8 JSON and returns the resulting data structure, or
C<undef> when the body is empty. Throws if the body is not valid JSON.

=head1 SEE ALSO

L<Azure::SDK::Core::Request>, L<Azure::SDK::Core::Error>

=cut
