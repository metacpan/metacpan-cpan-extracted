package Google::Cloud::Bigquery::Storage::V1::BigQueryReadClient;

use strict;
use warnings;
use Moo;
use Google::gRPC::Client;
use Google::Cloud::REST::Client;
use Google::Auth;
use Carp qw(croak);

use Protobuf;
use Google::Api::Common;
use Google::Cloud::Bigquery::Storage::V1::Arrow;
use Google::Cloud::Bigquery::Storage::V1::Avro;
use Google::Cloud::Bigquery::Storage::V1::Protobuf;
use Google::Cloud::Bigquery::Storage::V1::Annotations;
use Google::Cloud::Bigquery::Storage::V1::Table;
use Google::Cloud::Bigquery::Storage::V1::Stream;
use Google::Cloud::Bigquery::Storage::V1::Storage;

our $VERSION = '0.061';

has credentials => ( is => 'ro', required => 0 );
has transport   => ( is => 'rw' );

sub BUILD {
    my ($self) = @_;

    my $auth = $self->credentials;
    if (!defined $auth) {
        $auth = Google::Auth->default();
    } elsif (!eval { $auth->can('get_token') }) {
        croak 'Invalid credentials object: must implement get_token()';
    }
    my $token = $auth->get_token();

    my $target = 'bigquerystorage.googleapis.com:443';
    my $t = $self->transport || 'grpc';

    if (ref($t) && eval { $t->can('call') }) {
        # Already a transport object
    } elsif (lc($t) eq 'rest') {
        my $client = Google::Cloud::REST::Client->new(
            target     => $target,
            auth_token => $token,
        );
        $self->transport($client);
    } else {
        my $client = Google::gRPC::Client->new(
            target     => $target,
            auth_token => $token,
        );
        $self->transport($client);
    }
}

sub create_read_session {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Bigquery::Storage::V1::Storage::CreateReadSessionRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Bigquery::Storage::V1::Stream::ReadSession';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.bigquery.storage.v1.BigQueryRead/CreateReadSession',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.bigquery.storage.v1.BigQueryRead',
        method         => 'CreateReadSession',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}
1; # End of Google::Cloud::Bigquery::Storage::V1::BigQueryReadClient

__END__

=head1 NAME

Google::Cloud::Bigquery::Storage::V1::BigQueryReadClient - Client library for Google Cloud Services

=head1 SYNOPSIS

    use Google::Cloud::Bigquery::Storage::V1::BigQueryReadClient;
    use Google::Auth;

    my $auth = Google::Auth->default();

    # 1. High-performance gRPC Transport (Default)
    my $grpc_client = Google::Cloud::Bigquery::Storage::V1::BigQueryReadClient->new(
        credentials => $auth,
        transport   => 'grpc', # Optional: 'grpc' is default
    );

    # 2. HTTP/REST Transport
    my $rest_client = Google::Cloud::Bigquery::Storage::V1::BigQueryReadClient->new(
        credentials => $auth,
        transport   => 'rest',
    );

    # Execute service methods
    my $res = $grpc_client->some_method( %params );

=head1 DESCRIPTION

C<Google::Cloud::Bigquery::Storage::V1::BigQueryReadClient> is an auto-generated client library for Google Cloud Services.

It provides a unified client interface supporting both high-performance HTTP/2 gRPC and HTTP/REST transports, with automatic Google Cloud Application Default Credentials (ADC) resolution and typed Protocol Buffers message handling.

=head1 SOURCE

Generated from the following Protocol Buffers schemas:

=over 4

=item * C<googleapis/google/cloud/bigquery/storage/v1/annotations.proto>

=item * C<googleapis/google/cloud/bigquery/storage/v1/arrow.proto>

=item * C<googleapis/google/cloud/bigquery/storage/v1/avro.proto>

=item * C<googleapis/google/cloud/bigquery/storage/v1/protobuf.proto>

=item * C<googleapis/google/cloud/bigquery/storage/v1/storage.proto>

=item * C<googleapis/google/cloud/bigquery/storage/v1/stream.proto>

=item * C<googleapis/google/cloud/bigquery/storage/v1/table.proto>



=back

=head1 CONSTRUCTOR

=head2 new

    my $client = Google::Cloud::Bigquery::Storage::V1::BigQueryReadClient->new(
        credentials => $auth,   # Optional: Google::Auth object (defaults to ADC)
        transport   => 'grpc', # Optional: 'grpc' (default) or 'rest'
    );

=head1 ATTRIBUTES

=head2 credentials

Returns or accepts the L<Google::Auth> credentials object.

=head2 transport

Returns or accepts the active transport object (L<Google::gRPC::Client> or L<Google::Cloud::REST::Client>).

=head1 METHODS

=head2 METHODS

The following RPC methods are available in this client:

=over 4

=item * B<create_read_session>

    my $response = $client->create_read_session(
        parent                   => $parent,
        read_session             => $read_session,
        max_stream_count         => $max_stream_count,
        preferred_min_stream_count => $preferred_min_stream_count,
    );

Calls the RPC method C<CreateReadSession> on C<google.cloud.bigquery.storage.v1.BigQueryRead>.

Request: L<Google::Cloud::Bigquery::Storage::V1::Storage::CreateReadSessionRequest>

Returns: L<Google::Cloud::Bigquery::Storage::V1::Stream::ReadSession>

Parameters:

=over 4

=item * C<parent> - C<string>

=item * C<read_session> - L<Google::Cloud::Bigquery::Storage::V1::Stream::ReadSession>

=item * C<max_stream_count> - C<int32>

=item * C<preferred_min_stream_count> - C<int32>

=back

=back



=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
