use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Core;
use Azure::SDK::Core::ClientOptions;
use Azure::SDK::Core::Pager;
use Azure::SDK::Core::Request;
use Azure::SDK::Core::Credential::Sas;
use Azure::SDK::Storage::Blobs::ConnectionString;
use Azure::SDK::Storage::Blobs::Serializer;
use Azure::SDK::Storage::Blobs::SharedKey;
use Azure::SDK::Storage::Blobs::Uri;

class Azure::SDK::Storage::Blobs {
    use Carp qw(croak);
    use Scalar::Util qw(blessed);
    use URI ();

    use constant API_VERSION => '2025-11-05';

    field $connection_string :param = undef;
    field $endpoint          :param = undef;
    field $credential        :param = undef;
    field $options           :param = undef;

    field $connection :reader = undef;
    field $uri        :reader = undef;
    field $serializer :reader = undef;
    field $core       :reader = undef;

    ADJUST {
        croak 'Blob connection_string cannot be combined with endpoint or credential'
            if defined $connection_string && (defined $endpoint || defined $credential);

        my $auth_credential;
        my @signers;
        if (defined $connection_string) {
            $connection = blessed($connection_string)
                && $connection_string->isa('Azure::SDK::Storage::Blobs::ConnectionString')
                ? $connection_string
                : Azure::SDK::Storage::Blobs::ConnectionString->parse($connection_string);
            $uri = Azure::SDK::Storage::Blobs::Uri->from_connection_string($connection);
            $auth_credential = $connection->credential;
            push @signers, Azure::SDK::Storage::Blobs::SharedKey->new(
                credential  => $auth_credential,
                api_version => API_VERSION,
            ) if $auth_credential->isa('Azure::SDK::Core::Credential::SharedKey');
        }
        else {
            croak 'Blob endpoint is required for SAS authentication'
                unless defined $endpoint && length $endpoint;
            my $sas_url = URI->new($endpoint);
            my $sas_token = $sas_url->query;
            croak 'Blob SAS URL cannot be combined with a credential'
                if defined $sas_token && defined $credential;
            if (defined $sas_token) {
                $sas_url->query(undef);
                $auth_credential = Azure::SDK::Core::Credential::Sas->new(token => $sas_token);
                $endpoint = $sas_url->as_string;
            }
            else {
                croak 'Blob endpoint requires a SAS credential'
                    unless blessed($credential)
                        && $credential->isa('Azure::SDK::Core::Credential::Sas');
                $auth_credential = $credential;
            }
            $uri = Azure::SDK::Storage::Blobs::Uri->new(endpoint => $endpoint);
        }
        $auth_credential = $auth_credential->bound_to($uri->endpoint)
            if $auth_credential->isa('Azure::SDK::Core::Credential::Sas');
        $serializer = Azure::SDK::Storage::Blobs::Serializer->new;

        my $base = $options // Azure::SDK::Core::ClientOptions->new;
        croak 'Azure::SDK::Storage::Blobs options must be ClientOptions'
            unless blessed($base) && $base->isa('Azure::SDK::Core::ClientOptions');

        my $client_options = Azure::SDK::Core::ClientOptions->new(
            api_version         => API_VERSION,
            diagnostics_enabled => $base->diagnostics_enabled,
            user_agent          => $base->user_agent,
            max_retries         => $base->max_retries,
            base_delay          => $base->base_delay,
            default_headers     => {
                'x-ms-version' => API_VERSION,
                $base->default_headers->%*,
            },
            transport           => $base->transport,
            credential          => $auth_credential,
            logger              => $base->logger,
            max_response_bytes  => $base->max_response_bytes,
            per_call_policies   => $base->per_call_policies,
            per_try_policies    => [ $base->per_try_policies->@*, @signers ],
        );

        $core = Azure::SDK::Core->new(
            endpoint => $uri->endpoint,
            options  => $client_options,
        );
    }

    method create_container ($container, %options) {
        _reject_unknown_options( \%options, 'if_not_exists' );

        my $target = $uri->for_container($container, { restype => 'container' });
        my $request = Azure::SDK::Core::Request->new(
            method => 'PUT',
            url    => $target->{url},
        );

        my $response = eval { $core->send($request) };
        my $error    = $@;

        if ($error) {
            return undef
                if $options{if_not_exists}
                && blessed($error)
                && $error->isa('Azure::SDK::Core::Error')
                && ( $error->code // '' ) eq 'ContainerAlreadyExists';
            die $error;
        }

        return $response;
    }

    method delete_container ($container, %options) {
        _reject_unknown_options( \%options, 'if_exists' );

        my $target = $uri->for_container($container, { restype => 'container' });
        return $self->_send(
            method       => 'DELETE',
            target       => $target,
            ignored_code => $options{if_exists} ? 'ContainerNotFound' : undef,
        );
    }

    method upload_blob ($container, $blob, $body, %options) {
        _reject_unknown_options( \%options, qw(content_type if_match overwrite) );
        croak 'upload_blob requires a body'
            unless defined $body && !ref $body;

        my $bytes = $body;
        croak 'upload_blob body must be a byte string'
            unless utf8::downgrade($bytes, 1);

        croak 'upload_blob cannot combine if_match with overwrite => 0'
            if defined $options{if_match} && exists $options{overwrite} && !$options{overwrite};

        my %headers = (
            'Content-Length' => length($bytes),
            'x-ms-blob-type' => 'BlockBlob',
        );
        $headers{'Content-Type'} = $options{content_type}
            if defined $options{content_type};
        $headers{'If-Match'} = _strong_etag( $options{if_match} )
            if defined $options{if_match};
        $headers{'If-None-Match'} = '*'
            if exists $options{overwrite} && !$options{overwrite};

        return $self->_send(
            method  => 'PUT',
            target  => $uri->for_blob($container, $blob),
            headers => \%headers,
            body    => $bytes,
        );
    }

    method download_blob ($container, $blob, %options) {
        _reject_unknown_options( \%options, 'if_match' );

        my %headers;
        $headers{'If-Match'} = _strong_etag( $options{if_match} )
            if defined $options{if_match};

        return $self->_send(
            method  => 'GET',
            target  => $uri->for_blob($container, $blob),
            headers => \%headers,
        );
    }

    method get_blob_properties ($container, $blob, %options) {
        _reject_unknown_options( \%options, 'if_match' );

        my %headers;
        $headers{'If-Match'} = _strong_etag( $options{if_match} )
            if defined $options{if_match};

        return $self->_send(
            method  => 'HEAD',
            target  => $uri->for_blob($container, $blob),
            headers => \%headers,
        );
    }

    method delete_blob ($container, $blob, %options) {
        _reject_unknown_options( \%options, qw(if_exists if_match) );

        my %headers;
        $headers{'If-Match'} = _strong_etag( $options{if_match} )
            if defined $options{if_match};

        return $self->_send(
            method       => 'DELETE',
            target       => $uri->for_blob($container, $blob),
            headers      => \%headers,
            ignored_code => $options{if_exists} ? 'BlobNotFound' : undef,
        );
    }

    method list_blobs ($container, %options) {
        _reject_unknown_options( \%options, qw(marker max_results prefix) );

        my %query = (
            restype => 'container',
            comp    => 'list',
        );
        $query{marker} = $options{marker} if defined $options{marker};
        $query{prefix} = $options{prefix} if defined $options{prefix};
        if (defined $options{max_results}) {
            croak 'list_blobs max_results must be a positive integer'
                unless $options{max_results} =~ /\A[0-9]+\z/ && $options{max_results} > 0;
            $query{maxresults} = $options{max_results};
        }

        my $response = $self->_send(
            method => 'GET',
            target => $uri->for_container($container, \%query),
        );

        return $serializer->parse_blob_list( $response->body );
    }

    method list_blobs_pager ($container, %options) {
        _reject_unknown_options( \%options, qw(marker max_results prefix) );

        my $continuation_token = delete $options{marker};
        return Azure::SDK::Core::Pager->new(
            continuation_token => $continuation_token,
            fetch_page => sub ($token) {
                my %page_options = %options;
                $page_options{marker} = $token if defined $token;
                return $self->list_blobs($container, %page_options);
            },
        );
    }

    method list_all_blobs ($container, %options) {
        _reject_unknown_options( \%options, qw(marker max_results prefix) );

        my @items;
        my %seen_markers;

        while (1) {
            my $page = $self->list_blobs($container, %options);
            push @items, $page->items->@*;
            last unless $page->has_more;

            my $marker = $page->next_marker;
            croak 'Blob listing returned a repeated continuation marker'
                if $seen_markers{$marker}++;
            $options{marker} = $marker;
        }

        return \@items;
    }

    method _send (%args) {
        my $request = Azure::SDK::Core::Request->new(
            method  => $args{method},
            url     => $args{target}{url},
            headers => $args{headers} // {},
            body    => $args{body},
        );

        my $response = eval { $core->send($request) };
        my $error    = $@;
        if ($error) {
            return undef
                if defined $args{ignored_code}
                && blessed($error)
                && $error->isa('Azure::SDK::Core::Error')
                && ( $error->code // '' ) eq $args{ignored_code};
            die $error;
        }

        return $response;
    }

    sub _reject_unknown_options ( $options, @allowed ) {
        my %allowed = map { $_ => 1 } @allowed;
        my @unknown = sort grep { !$allowed{$_} } keys %{$options};
        croak 'Unknown Blob operation option(s): ' . join( ', ', @unknown )
            if @unknown;
    }

    sub _strong_etag ($value) {
        my ($etag, $is_weak);

        if (blessed($value) && $value->isa('Azure::SDK::Storage::Blobs::BlobItem')) {
            $etag    = $value->etag;
            $is_weak = $value->etag_is_weak;
        }
        else {
            croak 'if_match must be an ETag string or BlobItem'
                if ref $value;
            $etag = $value;
            $is_weak = defined $etag && $etag =~ s/\AW\///i;
            $etag =~ s/\A"|"\z//g if defined $etag;
        }

        croak 'if_match requires a strong ETag'
            if $is_weak;
        croak 'if_match requires a non-empty ETag'
            unless defined $etag && length $etag;
        croak 'if_match ETag must not contain control characters or quotes'
            if $etag =~ /[\x00-\x1f\x7f"]/;

        return qq{"$etag"};
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Blobs - Azure Blob Storage client

=head1 SYNOPSIS

  my $client = Azure::SDK::Storage::Blobs->new(
      connection_string => $ENV{AZURE_STORAGE_CONNECTION_STRING},
  );

  $client->create_container('phase3-files', if_not_exists => 1);

=head1 DESCRIPTION

Runs Blob service operations through L<Azure::SDK::Core>, including Core retry,
diagnostics, and transport behavior. Shared Key signing or precomputed SAS
application runs once per pipeline try.

=head1 CONSTRUCTOR

=head2 new

Accepts C<connection_string> (an account key or C<SharedAccessSignature> Storage
connection string, or an L<Azure::SDK::Storage::Blobs::ConnectionString>), or
C<endpoint> with a L<Azure::SDK::Core::Credential::Sas>. C<endpoint> may instead
contain a precomputed SAS query. It must be a service endpoint, not a particular
blob URL. Do not combine these credential inputs. Optional C<options> must be
an L<Azure::SDK::Core::ClientOptions>.

=head1 METHODS

=head2 create_container

Creates a container. With C<if_not_exists =E<gt> 1>, a
C<ContainerAlreadyExists> response returns C<undef>; other failures throw an
L<Azure::SDK::Core::Error>.

=head2 delete_container

Deletes a container. C<if_exists> makes C<ContainerNotFound> return C<undef>.

=head2 upload_blob

Uploads one byte string as a Block Blob. Accepts C<content_type>, C<if_match>,
and C<overwrite>. C<overwrite =E<gt> 0> applies C<If-None-Match: *>.

=head2 download_blob

Downloads a Blob and returns the Core response, including body and response
headers. Accepts a strong C<if_match> ETag.

=head2 get_blob_properties

Sends a HEAD request and returns the Core response metadata. Accepts a strong
C<if_match> ETag.

=head2 delete_blob

Deletes a Blob. C<if_exists> makes C<BlobNotFound> return C<undef>. Accepts a
strong C<if_match> ETag.

=head2 list_blobs

Returns an L<Azure::SDK::Storage::Blobs::BlobPage>. Accepts C<prefix>, C<marker>,
and C<max_results> for explicit page traversal.

=head2 list_blobs_pager

Returns a lazy L<Azure::SDK::Core::Pager>. Accepts the same options as
C<list_blobs>; C<marker> resumes traversal and C<max_results> remains the
service request's per-page limit. No request is sent until a page or item is
consumed.

=head2 list_all_blobs

Follows every continuation marker and returns an array reference containing all
L<Azure::SDK::Storage::Blobs::BlobItem> objects. Accepts the same options as
C<list_blobs>. A repeated marker throws instead of looping indefinitely.

=cut