use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Core::Headers;

class Azure::SDK::Core::Request {
    use Carp qw(croak);

    # The :reader on $method generates an accessor literally named "method",
    # which the parser flags as ambiguous with the class-feature "method" keyword
    # used to declare the methods below. The keyword always wins (the accessor is
    # only reachable as $request->method), so silence the advisory noise locally.
    no warnings 'ambiguous';

    field $method  :param :reader = undef;
    field $url     :param :reader = undef;
    field $headers :param = {};
    field $body    :param :reader = undef;

    ADJUST {
        croak 'Azure::SDK::Core::Request requires a method'
            unless defined $method && length $method;
        croak 'Azure::SDK::Core::Request requires a url'
            unless defined $url && length $url;
        $method = uc $method;
        croak 'invalid HTTP method'
            if $method =~ /[^A-Z]/;
        croak 'invalid characters in url'
            if $url =~ /[\x00-\x20\x7f]/;
        $headers = Azure::SDK::Core::Headers->new(headers => $headers);
    }

    method headers () {
        return $headers->as_hashref;
    }

    method header ($name) {
        return $headers->get($name);
    }

    method set_header ($name, $value) {
        $headers->set($name, $value);
        return $self;
    }

    method set_url ($new_url) {
        croak 'invalid characters in url'
            if defined $new_url && $new_url =~ /[\x00-\x20\x7f]/;
        $url = $new_url;
        return $self;
    }

    method with_body ($new_body) {
        $body = $new_body;
        return $self;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Core::Request - HTTP request value object for the Perl Azure SDK core

=head1 SYNOPSIS

  use Azure::SDK::Core::Request;

  my $request = Azure::SDK::Core::Request->new(
      method  => 'get',
      url     => 'https://example.blob.core.windows.net/container',
      headers => { 'x-ms-version' => '2025-01-05' },
  );

  $request->set_header('Authorization', 'Bearer ...');
  my $auth = $request->header('authorization');

=head1 DESCRIPTION

C<Azure::SDK::Core::Request> is a small core C<class> object that holds the
pieces of an outbound HTTP request. Generated service clients build a request
and hand it to the pipeline; they never talk to the transport directly.

Header lookups and mutations are case-insensitive: header names are stored and
matched in lower case.

=head1 CONSTRUCTOR

=head2 new

Named parameters:

=over 4

=item C<method>

Required. The HTTP method. Normalized to upper case. Must contain only
letters (C<A-Z> after normalization); a C<method> containing digits,
punctuation, or control characters (for example embedded CR/LF) causes the
constructor to C<croak>.

=item C<url>

Required. The absolute request URL. Must not contain control characters
(C<\x00-\x20> or C<\x7f>, including CR/LF); such a C<url> causes the
constructor to C<croak>.

=item C<headers>

Optional hashref of request headers. Defaults to an empty hashref.

=item C<body>

Optional request body. Defaults to C<undef>.

=back

=head1 METHODS

=head2 header

  my $value = $request->header($name);

Returns the header value for C<$name>, matched case-insensitively.

=head2 set_header

  $request->set_header($name, $value);

Sets a header value and returns the request for chaining.

=head2 set_url

  $request->set_url($url);

Replaces the request URL and returns the request for chaining. Credentials that
authenticate via query string (for example SAS) use this. Rejects (C<croak>)
a C<$url> containing control characters (C<\x00-\x20> or C<\x7f>, including
CR/LF).

=head2 with_body

  $request->with_body($body);

Replaces the request body and returns the request for chaining.

=head1 SEE ALSO

L<Azure::SDK::Core::Response>, L<Azure::SDK::Core::Pipeline>

=cut
