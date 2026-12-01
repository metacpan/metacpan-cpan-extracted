use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK::Storage::Blobs::Uri {
    use Carp qw(croak);
    use URI ();

    # Azure Blob service limits.
    use constant MAX_BLOB_NAME_LENGTH   => 1024;
    use constant MAX_BLOB_NAME_SEGMENTS => 254;

    field $endpoint      :param :reader = undef;

    # Derived, never accepted: a caller-supplied path could sign one resource
    # while the request line asked for another.
    field $endpoint_path :reader = undef;

    ADJUST {
        croak 'Azure::SDK::Storage::Blobs::Uri requires an endpoint'
            unless defined $endpoint && length $endpoint;

        ( $endpoint, $endpoint_path ) = _normalize_endpoint($endpoint);
    }

    sub from_connection_string ( $class, $connection ) {
        return $class->new( endpoint => $connection->blob_endpoint );
    }

    # Shared with ConnectionString so direct construction, the documented
    # configuration-independent path, is not the one that skips validation.
    sub normalize_endpoint ( $class, $value ) {
        return _normalize_endpoint($value);
    }

    # Shared with Serializer so Encoded="true" blob names decode by these rules
    # rather than a looser copy of them.
    sub decode_component ( $class, $value ) {
        return _decode_segment($value);
    }

    method for_service ( $query = {} ) {
        return $self->_build( [], $query );
    }

    method for_container ( $container, $query = {} ) {
        return $self->_build( [ _validate_container_name($container) ], $query );
    }

    method for_blob ( $container, $blob, $query = {} ) {
        my $name = _validate_container_name($container);
        return $self->_build( [ $name, _validate_blob_name($blob) ], $query );
    }

    # Instance method on purpose. .NET's BlobUriBuilder and Python's
    # StorageAccountHostsMixin have to guess whether a URL is path-style or
    # host-style; knowing the endpoint means comparing instead of guessing, which
    # also makes a foreign URL a rejection rather than a parse (CWE-918).
    method parse ($url) {
        croak 'A URL is required'
            unless defined $url && length $url;
        croak 'URL must not contain a fragment'
            if $url =~ /#/;

        my ( $base, $query_string ) = split /\?/, $url, 2;

        croak 'URL does not belong to this endpoint'
            unless $base eq $endpoint || index( $base, $endpoint . '/' ) == 0;

        my $path = substr( $base, length $endpoint );
        $path =~ s{\A/}{};

        my ( $container, $blob );
        if ( length $path ) {
            # Only the first separator is structural.
            my ( $container_part, $blob_part ) = split m{/}, $path, 2;
            $container = _decode_segment($container_part);
            $blob = join '/', map { _decode_segment($_) } split m{/}, $blob_part, -1
                if defined $blob_part;
        }

        return {
            container => $container,
            blob      => $blob,
            query     => _parse_query($query_string),
        };
    }

    # Returns a hashref with everything both the transport and the shared-key
    # signer need: url, canonical_path, canonical_query.
    method _build ( $segments, $query ) {
        my %normalized = _validate_query($query);

        # "/" is ordinary in a blob name but a separator in the request line, so
        # split before encoding.
        my @parts = map { split m{/}, $_, -1 } @{$segments};

        my $suffix = @parts
            ? '/' . join( '/', map { _encode_segment($_) } @parts )
            : '/';

        # Shared Key canonicalizes the *encoded* path but the *decoded* query.
        # Signing the decoded path 403s every non-ASCII blob name.
        my $canonical_path = $endpoint_path . $suffix;

        # The service hashes UTF-8 octets, so "å" must contribute two bytes.
        my %canonical_query;
        for my $name ( keys %normalized ) {
            my $value = $normalized{$name};
            utf8::encode($value);
            $canonical_query{$name} = $value;
        }

        my $url = $endpoint . $suffix;

        if (%normalized) {
            $url .= '?' . join( '&',
                map { _encode_segment($_) . '=' . _encode_segment( $normalized{$_} ) }
                sort keys %normalized );
        }

        return {
            url             => $url,
            canonical_path  => $canonical_path,
            canonical_query => \%canonical_query,
        };
    }

    # Escapes everything outside the RFC 3986 unreserved set, so a caller cannot
    # smuggle a separator or delimiter into the request line (CWE-93, CWE-88).
    #
    # Encoding to UTF-8 is unconditional on purpose: Perl's UTF-8 flag does not
    # distinguish a character string from a byte string, so branching on it would
    # encode "\x{e5}" as %E5 instead of %C3%A5 and produce an unsigned URL.
    sub _encode_segment ($value) {
        my $bytes = $value;
        utf8::encode($bytes);
        $bytes =~ s/([^A-Za-z0-9\-\._~])/sprintf( '%%%02X', ord $1 )/ge;
        return $bytes;
    }

    # The inverse of _encode_segment.
    sub _decode_segment ($value) {
        croak 'Value contains a malformed percent-escape'
            if $value =~ /%(?![0-9A-Fa-f]{2})/;

        my $bytes = $value;
        $bytes =~ s/%([0-9A-Fa-f]{2})/chr hex $1/ge;

        croak 'Value contains invalid UTF-8'
            unless utf8::decode($bytes);

        return $bytes;
    }

    # Everything rejected here would otherwise be spliced into a request line: a
    # query or fragment would precede the container and blob segments, userinfo
    # would leak credentials into the target, and a relative segment would let
    # the signed and resolved paths diverge (CWE-88, CWE-22).
    sub _normalize_endpoint ($value) {
        croak 'Blob endpoint is required'
            unless defined $value && length $value;

        my $uri = URI->new($value);

        croak 'Blob endpoint must be an absolute http or https URI'
            unless defined $uri->scheme && $uri->scheme =~ /\Ahttps?\z/;
        croak 'Blob endpoint must include a host'
            unless defined $uri->host && length $uri->host;
        croak 'Blob endpoint must not include userinfo'
            if defined $uri->userinfo;
        croak 'Blob endpoint must not include a query string'
            if defined $uri->query;
        croak 'Blob endpoint must not include a fragment'
            if defined $uri->fragment;

        my $path = $uri->path // '';
        $path =~ s{/+\z}{};

        # Percent-encoding is passed through, matching .NET, Python, and Java,
        # all of which preserve it byte-exactly in the endpoint prefix. A
        # relative segment is not: no two reference SDKs agree on what it means,
        # and .NET silently retargets the account when it sees one.
        croak 'Blob endpoint path must not contain relative segments'
            if $path =~ m{(?:\A|/)\.\.?(?:/|\z)};

        # authority keeps the port exactly as configured; host_port would append
        # the scheme default port and change the endpoint the caller supplied.
        my $authority = $uri->scheme . '://' . $uri->authority;
        return ( $authority . $path, $path );
    }

    sub _parse_query ($query_string) {
        my %query;
        return \%query
            unless defined $query_string && length $query_string;

        for my $pair ( split /&/, $query_string, -1 ) {
            next unless length $pair;

            my ( $name, $value ) = split /=/, $pair, 2;
            my $key = lc _decode_segment($name);

            croak "Query parameter '$key' is repeated"
                if exists $query{$key};

            $query{$key} = defined $value ? _decode_segment($value) : '';
        }

        return \%query;
    }

    sub _validate_container_name ($name) {
        croak 'Container name is required'
            unless defined $name && length $name;
        croak 'Container name must be 3-63 characters of lowercase letters, '
            . 'digits, and single hyphens, starting and ending alphanumerically'
            unless $name =~ /\A[a-z0-9]+(?:-[a-z0-9]+)*\z/
            && length($name) >= 3
            && length($name) <= 63;

        return $name;
    }

    sub _validate_blob_name ($name) {
        croak 'Blob name is required'
            unless defined $name && length $name;
        croak 'Blob name exceeds ' . MAX_BLOB_NAME_LENGTH . ' characters'
            if length $name > MAX_BLOB_NAME_LENGTH;

        # Azurite 500s a whole container listing on an XML-illegal name, and
        # control characters would forge log lines (CWE-117).
        croak 'Blob name must not contain control characters'
            if $name =~ /[\x00-\x1f\x7f]/;

        # Leading, trailing, and repeated "/" are deliberately allowed: .NET
        # ships TrimBlobNameSlashes because such names occur, and its suite
        # round-trips "///blob///client///". Rejecting them would strand blobs.
        my @segments = split m{/}, $name, -1;
        croak 'Blob name exceeds ' . MAX_BLOB_NAME_SEGMENTS . ' path segments'
            if @segments > MAX_BLOB_NAME_SEGMENTS;

        # "." and ".." are the exception: joined with a literal "/", an
        # intermediary could resolve them to a different blob (CWE-22).
        for my $segment (@segments) {
            croak 'Blob name must not contain "." or ".." path segments'
                if $segment eq '.' || $segment eq '..';
        }

        return $name;
    }

    sub _validate_query ($query) {
        return () unless defined $query;
        croak 'Query parameters must be a hash reference'
            unless ref $query eq 'HASH';

        my %normalized;
        for my $name ( keys %{$query} ) {
            croak 'Query parameter names must be alphanumeric, "-", "_", or "."'
                unless defined $name && $name =~ /\A[A-Za-z0-9_.\-]+\z/;

            my $key = lc $name;
            croak "Query parameter '$name' is repeated"
                if exists $normalized{$key};

            my $value = $query->{$name};
            next unless defined $value;

            croak "Query parameter '$name' must not contain control characters"
                if $value =~ /[\x00-\x1f\x7f]/;

            $normalized{$key} = "$value";
        }

        return %normalized;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Blobs::Uri - build safely encoded Azure Blob request URLs

=head1 SYNOPSIS

  use Azure::SDK::Storage::Blobs::Uri;

  my $uri = Azure::SDK::Storage::Blobs::Uri->from_connection_string($connection);

  my $target = $uri->for_blob('phase3-files', 'nested/path with space/åß.txt');

  $target->{url};              # http://127.0.0.1:58354/devstoreaccount1/phase3-files/nested/path%20with%20space/%C3%A5%C3%9F.txt
  $target->{canonical_path};   # /devstoreaccount1/phase3-files/nested/path%20with%20space/%C3%A5%C3%9F.txt
  $target->{canonical_query};  # {}

=head1 DESCRIPTION

Builds Blob service URLs from untrusted container and blob names, and returns the
canonicalized path and query alongside the encoded URL so that shared-key signing
and the request line can never disagree.

Deriving all three from one place is what keeps signing correct, because Shared
Key does not treat them uniformly: the canonicalized resource uses the
B<encoded> URI path but the B<decoded> query values.

=head2 Encoding rules

Path segments are encoded independently. A blob name is split on C</>, each
segment is escaped down to the RFC 3986 unreserved set, and the segments are
rejoined with literal C</> characters. Untrusted text therefore cannot introduce
a path separator, a C<?>, or a C<#> into the request line.

Container names, blob names, and query values are B<character strings>, and are
encoded to UTF-8 octets before escaping. This is the same form
L<Azure::SDK::Storage::Blobs::Serializer> produces when it parses a listing, so a
name or continuation marker read from one response can be fed straight back into
the next request. Callers that hold raw bytes (for example a filename read from
disk) must decode them before passing them in.

=head2 Validation rules

=over 4

=item *

The endpoint must be an absolute C<http>/C<https> URI with a host and without
userinfo, query, fragment, or relative path segments. These checks run on every
construction path, including a bare C<endpoint> handed straight to C<new>, so
configuration that never passed through a connection string is not held to weaker
rules.

Percent-encoding in the endpoint path is preserved rather than rejected, decoded,
or re-encoded. Only the container and blob names this class appends are encoded.

=item *

Container names must follow the Azure rule of 3-63 characters of lowercase
letters, digits, and single interior hyphens.

=item *

Blob names are limited to 1024 characters and 254 path segments. Leading,
trailing, and repeated C</> characters are B<allowed>, because Azure stores such
names and a client that rejected them could not address them.

=item *

Blob names must not contain control characters. Azurite answers a container
listing containing such a name with HTTP 500 rather than the C<Encoded="true">
element real Azure returns, and control characters would also allow log-line
forgery.

=item *

Blob names must not contain C<.> or C<..> segments. Because segments are joined
with literal C</>, a relative segment could be resolved by an intermediary and
reach a different blob than the caller named. Azure itself accepts these names,
so this is a deliberate restriction; lifting it means encoding the dots as
C<%2E>, which changes the signed canonical path and needs live verification
first.

=item *

Query parameter names are restricted to alphanumerics, C<->, C<_>, and C<.>, are
lowercased for canonicalization, and are rejected when repeated. C<undef> values
are dropped; other values must not contain control characters.

=back

=head1 CONSTRUCTOR

=head2 new

Named parameter C<endpoint>, required. The absolute blob endpoint. A trailing
slash is removed, and the value is validated as described under
L</Validation rules>.

There is deliberately no way to supply the endpoint path. It is always derived
from C<endpoint>, so the path that is signed and the path that is requested
cannot be made to disagree. See L</endpoint_path>.

=head2 from_connection_string

  my $uri = Azure::SDK::Storage::Blobs::Uri->from_connection_string($connection);

Class method. Builds a URI factory from an
L<Azure::SDK::Storage::Blobs::ConnectionString>, using only its
C<blob_endpoint>.

=head2 normalize_endpoint

  my ( $endpoint, $path ) = Azure::SDK::Storage::Blobs::Uri->normalize_endpoint($value);

Class method. Validates a blob endpoint and returns it normalized alongside its
path component, croaking when the endpoint breaks any rule above.
L<Azure::SDK::Storage::Blobs::ConnectionString> uses this so C<BlobEndpoint> and
a directly supplied endpoint are validated by the same code.

=head2 decode_component

  my $value = Azure::SDK::Storage::Blobs::Uri->decode_component($encoded);

Class method. Percent-decodes a single URL component and reassembles the octets
into characters, croaking on an incomplete escape or on invalid UTF-8.
L<Azure::SDK::Storage::Blobs::Serializer> uses this to decode
C<Encoded="true"> blob names, so a name read from a listing is held to the same
rules as one read from a URL.

=head1 METHODS

=head2 endpoint_path

  # "/devstoreaccount1"
  Azure::SDK::Storage::Blobs::Uri->new(
      endpoint => 'http://127.0.0.1:10000/devstoreaccount1' )->endpoint_path;

  # ""
  Azure::SDK::Storage::Blobs::Uri->new(
      endpoint => 'https://myacct.blob.core.windows.net' )->endpoint_path;

Read-only. The path component of the endpoint, without a trailing slash, which
the shared-key signer prepends to the container and blob segments.

An emulator places the account name in the URL path, so this is
C</devstoreaccount1>; real Azure Storage places it in the host, so this is the
empty string. The same code path is therefore correct in both environments,
with no path-style heuristic and no configuration.

=head2 for_service

  my $target = $uri->for_service({ comp => 'list' });

Builds an account-level target.

=head2 for_container

  my $target = $uri->for_container($container, { restype => 'container' });

Builds a container-level target.

=head2 for_blob

  my $target = $uri->for_blob($container, $blob);

Builds a blob-level target.

=head2 parse

  my $parts = $uri->parse($url);

  $parts->{container};  # 'phase3-files'
  $parts->{blob};       # 'nested/path with space/åß.txt'
  $parts->{query};      # { comp => 'list' }

The inverse of C<for_container> and C<for_blob>. Decomposes a URL back into its
container name, blob name, and query parameters, percent-decoding each part and
reassembling the UTF-8 octets into characters. C<container> and C<blob> are
C<undef> when the URL does not reach that level.

This is an instance method rather than a class method because the endpoint is
the reference point. The URL must lie under this instance's endpoint, and one
that does not is rejected rather than parsed, so a URL from an untrusted source
cannot be turned into names that a later request would sign.

Parsing does not re-apply the name validation rules used when building. The
service is the authority on what it stores, and a response may legitimately
reference names this client would decline to construct.

C<< $uri->parse( $uri->for_blob($c, $b)->{url} ) >> returns C<$c> and C<$b>
unchanged, which is the round-trip property the unit tests assert.

=head2 Return value

All three methods return a hash reference:

=over 4

=item C<url>

The absolute, fully percent-encoded request URL.

=item C<canonical_path>

The percent-encoded URI path, including the endpoint path prefix. The shared-key
signer prepends C</{account}> to this value to form the canonicalized resource.

The encoded form is not incidental. Signing the decoded path instead makes every
request carrying a non-ASCII blob name fail with HTTP 403, which was confirmed
against Azurite 3.35.0 during Step 1 protocol capture.

=item C<canonical_query>

The normalized query parameters, with lowercased names and percent-decoded UTF-8
octet values. Query values are canonicalized decoded, unlike the path. The octets
matter for the same reason: the service hashes the UTF-8 bytes of a decoded
continuation marker, so a marker containing C<å> contributes two bytes.

=back

=head1 SEE ALSO

L<Azure::SDK::Storage::Blobs::ConnectionString>

=cut
