use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK::Storage::Blobs::ConnectionString {
    use Carp qw(croak);
    use bytes ();
    use MIME::Base64 qw(decode_base64 encode_base64);
    use Azure::SDK::Core::Credential::Sas;
    use Azure::SDK::Core::SecretString;
    use Azure::SDK::Core::Credential::SharedKey;
    use Azure::SDK::Storage::Blobs::Uri;

    # Defence-in-depth cap on parsing work (CWE-770).
    use constant MAX_LENGTH => 8 * 1024;

    use constant DEFAULT_ENDPOINT_SUFFIX => 'core.windows.net';

    # RFC 1035 limit on a fully qualified domain name.
    use constant MAX_ENDPOINT_SUFFIX_LENGTH => 253;

    # One DNS label: alphanumeric ends, optional interior hyphens.
    my $DNS_LABEL = qr/[A-Za-z0-9](?:[A-Za-z0-9\-]*[A-Za-z0-9])?/;

    field $blob_endpoint :param :reader = undef;
    field $account_name  :param :reader = undef;
    field $account_key   :param         = undef;
    field $shared_access_signature :param = undef;

    field $endpoint_path :reader = undef;
    field $credential            = undef;

    ADJUST {
        croak 'AccountKey cannot be combined with SharedAccessSignature'
            if defined $account_key && defined $shared_access_signature;
        croak 'Azure::SDK::Storage::Blobs::ConnectionString requires an account_key or SharedAccessSignature'
            unless defined $account_key || defined $shared_access_signature;
        croak 'Azure::SDK::Storage::Blobs::ConnectionString requires an account_name for Shared Key'
            if defined $account_key && !(defined $account_name && length $account_name);
        croak 'Azure::SDK::Storage::Blobs::ConnectionString requires a blob_endpoint'
            unless defined $blob_endpoint && length $blob_endpoint;

        croak 'AccountName must be 3-24 alphanumeric characters'
            if defined $account_name && $account_name !~ /\A[A-Za-z0-9]{3,24}\z/;

        # Validate the shape without ever putting the key in an error message.
        croak 'AccountKey is not valid base64'
            if defined $account_key && !_looks_like_base64($account_key);

        ( $blob_endpoint, $endpoint_path )
            = Azure::SDK::Storage::Blobs::Uri->normalize_endpoint($blob_endpoint);

        $account_key = Azure::SDK::Core::SecretString->new(value => $account_key)
            if defined $account_key;
        if (defined $shared_access_signature) {
            $credential = Azure::SDK::Core::Credential::Sas->new(
                token => $shared_access_signature,
            );
            $shared_access_signature = Azure::SDK::Core::SecretString->new(
                value => $shared_access_signature,
            );
        }
    }

    # Class method: parse a Storage connection string. Both the account form the
    # Azure portal emits and the explicit-endpoint form emulators emit are
    # accepted.
    sub parse ( $class, $text ) {
        croak 'Azure::SDK::Storage::Blobs::ConnectionString->parse requires a connection string'
            unless defined $text && length $text;

        # bytes::length, not length: the cap is documented in bytes, and Perl's
        # length counts characters, so a decoded value could carry twice this
        # many octets while appearing to fit.
        croak 'Connection string exceeds ' . MAX_LENGTH . ' bytes'
            if bytes::length($text) > MAX_LENGTH;
        croak 'Connection string contains control characters'
            if $text =~ /[\x00-\x08\x0a-\x1f\x7f]/;

        my %fields;
        for my $segment ( split /;/, $text, -1 ) {
            next unless $segment =~ /\S/;

            my ( $name, $value ) = $segment =~ /\A\s*([^=]+?)\s*=(.*)\z/s;
            croak 'Connection string segment is not a name=value pair'
                unless defined $name && length $name;

            my $key = lc $name;
            croak "Connection string repeats the '$name' field"
                if exists $fields{$key};

            $fields{$key} = $value;
        }

        croak 'UseDevelopmentStorage is not supported; supply AccountName and '
            . 'AccountKey explicitly, plus BlobEndpoint when targeting an emulator'
            if exists $fields{usedevelopmentstorage};

        if (!defined $fields{sharedaccesssignature}) {
            for my $required (qw(accountname accountkey)) {
                croak "Connection string is missing the required '$required' field"
                    unless defined $fields{$required} && length $fields{$required};
            }
        }
        elsif (!defined $fields{blobendpoint} && !defined $fields{accountname}) {
            croak 'SAS connection string requires BlobEndpoint or AccountName';
        }

        # Only required when the endpoint cannot be derived: an emulator, a
        # custom domain, or any non-standard host.
        my $endpoint = $fields{blobendpoint};
        $endpoint = _derive_endpoint(
            $fields{defaultendpointsprotocol},
            $fields{accountname},
            $fields{endpointsuffix},
        ) unless defined $endpoint && length $endpoint;

        return $class->new(
            account_name  => $fields{accountname},
            account_key   => $fields{accountkey},
            blob_endpoint => $endpoint,
            shared_access_signature => $fields{sharedaccesssignature},
        );
    }

    method credential () {
        return $credential if defined $credential;
        $credential //= Azure::SDK::Core::Credential::SharedKey->new(
            account_name => $account_name,
            account_key  => $account_key->reveal,
        );
        return $credential;
    }

    method to_string () {
        return "BlobEndpoint=$blob_endpoint;SharedAccessSignature=[REDACTED]"
            if defined $shared_access_signature;
        return "AccountName=$account_name;BlobEndpoint=$blob_endpoint;AccountKey=[REDACTED]";
    }

    sub _looks_like_base64 ($value) {
        return 0 unless $value =~ m{\A[A-Za-z0-9+/]+={0,2}\z};
        return 0 if length($value) % 4;
        return length decode_base64($value) ? 1 : 0;
    }

    # The suffix becomes part of a signed hostname, so it is held to a bare DNS
    # name: a scheme, userinfo, port, path, or query could otherwise redirect a
    # signed request to a host the caller never named (CWE-918).
    sub _derive_endpoint ( $protocol, $account, $suffix ) {
        $protocol = defined $protocol && length $protocol ? lc $protocol : 'https';
        croak 'DefaultEndpointsProtocol must be http or https'
            unless $protocol eq 'http' || $protocol eq 'https';

        if ( defined $suffix ) {
            croak 'EndpointSuffix must be a bare DNS suffix'
                unless length($suffix) <= MAX_ENDPOINT_SUFFIX_LENGTH
                && $suffix =~ /\A$DNS_LABEL(?:\.$DNS_LABEL)*\z/;
        }
        else {
            $suffix = DEFAULT_ENDPOINT_SUFFIX;
        }

        return "$protocol://$account.blob.$suffix";
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Blobs::ConnectionString - parse an Azure Storage blob connection string

=head1 SYNOPSIS

  use Azure::SDK::Storage::Blobs::ConnectionString;

  my $connection = Azure::SDK::Storage::Blobs::ConnectionString->parse(
      $ENV{BLOBS_CONNECTIONSTRING} // $ENV{ConnectionStrings__blobs}
  );

  $connection->blob_endpoint;   # http://127.0.0.1:58354/devstoreaccount1
  $connection->endpoint_path;   # /devstoreaccount1
  $connection->account_name;    # devstoreaccount1
  $connection->credential;      # Azure::SDK::Core::Credential::SharedKey

=head1 DESCRIPTION

Parses and validates an Azure Storage blob connection string. Two shapes are
supported.

The account form the Azure portal emits, where the endpoint is derived:

  DefaultEndpointsProtocol=https;AccountName=<name>;AccountKey=<base64>

The explicit-endpoint form, used when the endpoint cannot be derived from the
account name -- a local emulator on an arbitrary port, or a custom domain:

  DefaultEndpointsProtocol=http;AccountName=devstoreaccount1;AccountKey=<base64>;BlobEndpoint=http://127.0.0.1:58354/devstoreaccount1;

Alternatively C<SharedAccessSignature> accepts a precomputed SAS instead of
C<AccountKey>. Supply C<BlobEndpoint> or C<AccountName> to derive the standard
endpoint; do not combine the key and SAS. Field names are matched
case-insensitively, unrecognized fields are ignored, and a trailing C<;> is
tolerated.

=head2 Endpoint derivation

When C<BlobEndpoint> is absent, the endpoint is built as
C<< {protocol}://{account}.blob.{suffix} >>. C<EndpointSuffix> selects a
sovereign cloud and defaults to C<core.windows.net>; C<DefaultEndpointsProtocol>
selects the scheme and defaults to C<https>. An explicit C<BlobEndpoint> always
wins, which is what makes emulators and custom domains work.

C<EndpointSuffix> is held to a bare DNS suffix of at most 253 characters. It
becomes part of a hostname that requests are signed against, so a value carrying
a scheme, userinfo, port, path, or query is rejected rather than spliced into the
endpoint.

Parsing is deliberately strict, because the parsed values are used to build URLs
and to sign requests:

=over 4

=item *

A repeated field name is rejected rather than silently resolved, so a merged or
tampered configuration value cannot quietly change the endpoint or key.

=item *

C<UseDevelopmentStorage=true> is rejected. The shorthand implies an emulator on
the fixed port 10000, which a container-hosted emulator will not necessarily be
published on. Supply C<BlobEndpoint> instead.

=item *

C<BlobEndpoint>, when supplied, must be an absolute C<http>/C<https> URI with a
host and without userinfo, query, fragment, or relative path segments. The same
rules are applied by L<Azure::SDK::Storage::Blobs::Uri>, so an endpoint faces one
set of checks however it was configured.

=item *

C<AccountName> must be 3-24 alphanumeric characters, which keeps separators and
control characters out of the C<Authorization> header and the canonicalized
resource.

=item *

C<AccountKey> is shape-checked as base64 and immediately wrapped in an
L<Azure::SDK::Core::SecretString>. Neither the validation errors nor
C<to_string> ever include the key.

=item *

The 8 KiB input cap is measured in bytes, not characters, so a decoded value
cannot exceed the documented bound while appearing to fit inside it.

=back

=head2 Endpoint path

C<endpoint_path> is the path component of C<blob_endpoint>, normalized without a
trailing slash. Emulators such as Azurite place the account name in the URL path
(C</devstoreaccount1>) rather than in the host. Shared-key canonicalization is
defined over the full request URI path, so the signer must prepend this path to
the container and blob segments. Against real Azure Storage the account is part
of the host and C<endpoint_path> is the empty string, which makes the same code
path correct in both environments.

=head1 CONSTRUCTOR

=head2 new

Named parameters C<blob_endpoint> and either C<account_name> with
C<account_key>, or C<shared_access_signature>. C<parse> is the constructor to
prefer, because it is the one that can derive an endpoint.

=head2 parse

  my $connection = Azure::SDK::Storage::Blobs::ConnectionString->parse($text);

Class method. Parses and validates a connection string, croaking with a
non-sensitive message when it is malformed.

=head1 METHODS

=head2 blob_endpoint

The normalized endpoint, without a trailing slash.

=head2 endpoint_path

The path component of the endpoint, without a trailing slash. Empty string when
the endpoint has no path.

=head2 account_name

The storage account name.

=head2 credential

Returns a memoized L<Azure::SDK::Core::Credential::SharedKey> built from the
account name and key.

=head2 to_string

A log-safe summary. The account key is rendered as C<[REDACTED]>.

=head1 SEE ALSO

L<Azure::SDK::Storage::Blobs::Uri>, L<Azure::SDK::Core::Credential::SharedKey>

=cut
