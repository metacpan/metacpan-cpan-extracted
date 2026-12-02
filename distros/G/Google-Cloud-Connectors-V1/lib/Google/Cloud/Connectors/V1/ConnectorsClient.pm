package Google::Cloud::Connectors::V1::ConnectorsClient;

use strict;
use warnings;
use Moo;
use Google::gRPC::Client;
use Google::Cloud::REST::Client;
use Google::Auth;
use Carp qw(croak);

use Protobuf;
use Google::Api::Common;
use Google::Cloud::Connectors::V1::DestinationConfig;
use Google::Cloud::Connectors::V1::Runtime;
use Google::Cloud::Connectors::V1::Settings;
use Google::Cloud::Connectors::V1::Common;
use Google::Cloud::Connectors::V1::Authconfig;
use Google::Cloud::Connectors::V1::Provider;
use Google::Cloud::Connectors::V1::Connector;
use Google::Cloud::Connectors::V1::SslConfig;
use Google::Cloud::Connectors::V1::Connection;
use Google::Cloud::Connectors::V1::ConnectorVersion;
use Google::Cloud::Connectors::V1::ConnectorsService;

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

    my $target = 'connectors.googleapis.com:443';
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

sub list_connections {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Connectors::V1::Connection::ListConnectionsRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Connectors::V1::Connection::ListConnectionsResponse';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.connectors.v1.Connectors/ListConnections',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.connectors.v1.Connectors',
        method         => 'ListConnections',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub refresh_connection_schema_metadata {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Connectors::V1::Connection::RefreshConnectionSchemaMetadataRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Longrunning::Operations::Operation';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.connectors.v1.Connectors/RefreshConnectionSchemaMetadata',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.connectors.v1.Connectors',
        method         => 'RefreshConnectionSchemaMetadata',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}
1; # End of Google::Cloud::Connectors::V1::ConnectorsClient

__END__

=head1 NAME

Google::Cloud::Connectors::V1::ConnectorsClient - Client library for Google Cloud Services

=head1 SYNOPSIS

    use Google::Cloud::Connectors::V1::ConnectorsClient;
    use Google::Auth;

    my $auth = Google::Auth->default();

    # 1. High-performance gRPC Transport (Default)
    my $grpc_client = Google::Cloud::Connectors::V1::ConnectorsClient->new(
        credentials => $auth,
        transport   => 'grpc', # Optional: 'grpc' is default
    );

    # 2. HTTP/REST Transport
    my $rest_client = Google::Cloud::Connectors::V1::ConnectorsClient->new(
        credentials => $auth,
        transport   => 'rest',
    );

    # Execute service methods
    my $res = $grpc_client->some_method( %params );

=head1 DESCRIPTION

C<Google::Cloud::Connectors::V1::ConnectorsClient> is an auto-generated client library for Google Cloud Services.

It provides a unified client interface supporting both high-performance HTTP/2 gRPC and HTTP/REST transports, with automatic Google Cloud Application Default Credentials (ADC) resolution and typed Protocol Buffers message handling.

=head1 SOURCE

Generated from the following Protocol Buffers schemas:

=over 4

=item * C<googleapis/google/cloud/connectors/v1/authconfig.proto>

=item * C<googleapis/google/cloud/connectors/v1/common.proto>

=item * C<googleapis/google/cloud/connectors/v1/connection.proto>

=item * C<googleapis/google/cloud/connectors/v1/connector.proto>

=item * C<googleapis/google/cloud/connectors/v1/connector_version.proto>

=item * C<googleapis/google/cloud/connectors/v1/connectors_service.proto>

=item * C<googleapis/google/cloud/connectors/v1/destination_config.proto>

=item * C<googleapis/google/cloud/connectors/v1/provider.proto>

=item * C<googleapis/google/cloud/connectors/v1/runtime.proto>

=item * C<googleapis/google/cloud/connectors/v1/settings.proto>

=item * C<googleapis/google/cloud/connectors/v1/ssl_config.proto>



=back

=head1 CONSTRUCTOR

=head2 new

    my $client = Google::Cloud::Connectors::V1::ConnectorsClient->new(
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

=item * B<list_connections>

    my $response = $client->list_connections(
        parent                   => $parent,
        page_size                => $page_size,
        page_token               => $page_token,
        filter                   => $filter,
        order_by                 => $order_by,
        view                     => $view,
    );

Calls the RPC method C<ListConnections> on C<google.cloud.connectors.v1.Connectors>.

Request: L<Google::Cloud::Connectors::V1::Connection::ListConnectionsRequest>

Returns: L<Google::Cloud::Connectors::V1::Connection::ListConnectionsResponse>

Parameters:

=over 4

=item * C<parent> - C<string>

=item * C<page_size> - C<int32>

=item * C<page_token> - C<string>

=item * C<filter> - C<string>

=item * C<order_by> - C<string>

=item * C<view> - L<Google::Cloud::Connectors::V1::Connection::ConnectionView>

=back

=item * B<refresh_connection_schema_metadata>

    my $response = $client->refresh_connection_schema_metadata(
        name                     => $name,
    );

Calls the RPC method C<RefreshConnectionSchemaMetadata> on C<google.cloud.connectors.v1.Connectors>.

Request: L<Google::Cloud::Connectors::V1::Connection::RefreshConnectionSchemaMetadataRequest>

Returns: L<Google::Longrunning::Operations::Operation>

Parameters:

=over 4

=item * C<name> - C<string>

=back

=back



=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
